-- Tighten distributor management and include distributor cash receipts.
drop policy if exists merchant_distributors_member_all on public.merchant_distributors;
drop policy if exists merchant_distributors_member_select on public.merchant_distributors;
drop policy if exists merchant_distributors_management_insert on public.merchant_distributors;
drop policy if exists merchant_distributors_management_update on public.merchant_distributors;
create policy merchant_distributors_member_select on public.merchant_distributors for select to authenticated
 using (private.is_merchant_member(organization_id));
create policy merchant_distributors_management_insert on public.merchant_distributors for insert to authenticated
 with check (private.is_merchant_member(organization_id) and exists(
  select 1 from public.merchant_members m where m.organization_id=merchant_distributors.organization_id
  and m.user_id=(select auth.uid()) and m.active=true and m.role in ('owner','admin','manager')
 ));
create policy merchant_distributors_management_update on public.merchant_distributors for update to authenticated
 using (private.is_merchant_member(organization_id) and exists(
  select 1 from public.merchant_members m where m.organization_id=merchant_distributors.organization_id
  and m.user_id=(select auth.uid()) and m.active=true and m.role in ('owner','admin','manager')
 ))
 with check (private.is_merchant_member(organization_id) and exists(
  select 1 from public.merchant_members m where m.organization_id=merchant_distributors.organization_id
  and m.user_id=(select auth.uid()) and m.active=true and m.role in ('owner','admin','manager')
 ));

create or replace function public.assign_merchant_stock_to_distributor(
 p_organization_id uuid,p_location_id uuid,p_distributor_id uuid,p_product_id uuid,
 p_quantity numeric,p_unit_price numeric,p_notes text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_role text; v_stock numeric; v_assignment uuid;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not private.is_merchant_member(p_organization_id) then raise exception 'Not a member of this merchant'; end if;
 select role into v_role from public.merchant_members where organization_id=p_organization_id and user_id=v_user and active=true;
 if v_role not in ('owner','admin','manager') then raise exception 'Only management can assign distributor stock'; end if;
 if p_quantity is null or p_quantity<=0 or p_unit_price is null or p_unit_price<0 then raise exception 'Invalid quantity or price'; end if;
 if not exists(select 1 from public.merchant_subscriptions s where s.organization_id=p_organization_id and s.status in ('trialing','active') and (s.status<>'trialing' or s.trial_ends_at>now()) and (s.current_period_end is null or s.current_period_end>now() or s.lifetime=true)) then raise exception 'Subscription is not active'; end if;
 if not exists(select 1 from public.merchant_locations l where l.id=p_location_id and l.organization_id=p_organization_id and l.active=true) then raise exception 'Invalid stock location'; end if;
 if not exists(select 1 from public.merchant_distributors d where d.id=p_distributor_id and d.organization_id=p_organization_id and d.active=true) then raise exception 'Distributor not found or inactive'; end if;
 if not exists(select 1 from public.merchant_products p where p.id=p_product_id and p.organization_id=p_organization_id and p.active=true and p.product_type<>'service') then raise exception 'Product not found or not a stock item'; end if;
 select quantity into v_stock from public.merchant_stock where organization_id=p_organization_id and location_id=p_location_id and product_id=p_product_id for update;
 if not found or v_stock<p_quantity then raise exception 'Insufficient stock to assign'; end if;
 update public.merchant_stock set quantity=quantity-p_quantity,updated_at=now() where organization_id=p_organization_id and location_id=p_location_id and product_id=p_product_id;
 insert into public.merchant_stock_movements(organization_id,location_id,product_id,movement_type,quantity,note,created_by)
 values(p_organization_id,p_location_id,p_product_id,'transfer_out',p_quantity,'تسليم للموزع: '||coalesce(p_notes,''),v_user);
 insert into public.merchant_distributor_assignments(organization_id,distributor_id,location_id,product_id,quantity_assigned,quantity_remaining,unit_price,notes,created_by)
 values(p_organization_id,p_distributor_id,p_location_id,p_product_id,p_quantity,p_quantity,p_unit_price,p_notes,v_user)
 returning id into v_assignment;
 return jsonb_build_object('assignment_id',v_assignment,'quantity_assigned',p_quantity,'quantity_remaining',p_quantity);
end $$;
revoke all on function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) from public,anon;
grant execute on function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) to authenticated;

create or replace function public.record_merchant_distributor_sale(
 p_organization_id uuid,p_assignment_id uuid,p_quantity numeric,p_unit_price numeric,
 p_paid numeric default 0,p_customer_name text default null,p_notes text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_role text; v_a record; v_sale uuid; v_total numeric(14,2); v_session uuid;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not private.is_merchant_member(p_organization_id) then raise exception 'Not a member of this merchant'; end if;
 select role into v_role from public.merchant_members where organization_id=p_organization_id and user_id=v_user and active=true;
 if v_role not in ('owner','admin','manager','cashier') then raise exception 'Role cannot record distributor sales'; end if;
 if p_quantity is null or p_quantity<=0 or p_unit_price is null or p_unit_price<0 then raise exception 'Invalid quantity or price'; end if;
 select * into v_a from public.merchant_distributor_assignments where id=p_assignment_id and organization_id=p_organization_id for update;
 if not found or v_a.status in ('completed','returned') then raise exception 'Assignment is not active'; end if;
 if p_quantity>v_a.quantity_remaining then raise exception 'Quantity exceeds distributor balance'; end if;
 v_total:=round(p_quantity*p_unit_price,2);
 if coalesce(p_paid,0)<0 or coalesce(p_paid,0)>v_total then raise exception 'Invalid paid amount'; end if;
 insert into public.merchant_distributor_sales(organization_id,distributor_id,assignment_id,product_id,quantity,unit_price,total,paid,customer_name,notes,created_by)
 values(p_organization_id,v_a.distributor_id,p_assignment_id,v_a.product_id,p_quantity,p_unit_price,v_total,coalesce(p_paid,0),p_customer_name,p_notes,v_user)
 returning id into v_sale;
 if coalesce(p_paid,0)>0 then
  select id into v_session from public.merchant_cash_sessions where organization_id=p_organization_id and status='open' order by opened_at desc limit 1 for update;
  if v_session is not null then
   insert into public.merchant_cash_movements(organization_id,session_id,source_type,direction,amount,payment_method,reference,notes,created_by)
   values(p_organization_id,v_session,'manual_in','in',p_paid,'cash','Distributor sale '||v_sale,'مقبوضات بيع موزع: '||coalesce(p_customer_name,''),v_user);
  end if;
 end if;
 update public.merchant_distributor_assignments set quantity_remaining=quantity_remaining-p_quantity,
 status=case when quantity_remaining-p_quantity=0 then 'completed' else 'in_progress' end where id=p_assignment_id;
 return jsonb_build_object('sale_id',v_sale,'total',v_total,'paid',coalesce(p_paid,0),'remaining_quantity',v_a.quantity_remaining-p_quantity);
end $$;
revoke all on function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) from public,anon;
grant execute on function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) to authenticated;

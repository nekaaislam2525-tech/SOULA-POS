create unique index if not exists merchant_cash_one_open_session_per_org
on public.merchant_cash_sessions (organization_id)
where status = 'open';

create or replace function private.adjust_merchant_stock(
  p_organization_id uuid, p_location_id uuid, p_product_id uuid, p_delta numeric, p_note text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_role text; v_product record; v_current numeric(14,3); v_next numeric(14,3);
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not private.is_merchant_member(p_organization_id) then raise exception 'Not a member of this merchant'; end if;
  select role into v_role from public.merchant_members where organization_id=p_organization_id and user_id=v_user and active=true;
  if v_role not in ('owner','admin','manager') then raise exception 'Only managers can adjust stock'; end if;
  if p_delta is null or p_delta=0 then raise exception 'Adjustment quantity cannot be zero'; end if;
  if not exists(select 1 from public.merchant_subscriptions s where s.organization_id=p_organization_id and s.status in ('trialing','active') and (s.status<>'trialing' or s.trial_ends_at>now()) and (s.current_period_end is null or s.current_period_end>now() or s.lifetime=true)) then raise exception 'Subscription is not active'; end if;
  if not exists(select 1 from public.merchant_locations where id=p_location_id and organization_id=p_organization_id and active=true) then raise exception 'Invalid stock location'; end if;
  select id,name_ar,product_type,active into v_product from public.merchant_products where id=p_product_id and organization_id=p_organization_id for update;
  if not found or not v_product.active or v_product.product_type='service' then raise exception 'Product is not an active stock item'; end if;
  select quantity into v_current from public.merchant_stock where organization_id=p_organization_id and location_id=p_location_id and product_id=p_product_id for update;
  v_current := coalesce(v_current,0); v_next := v_current + p_delta;
  if v_next < 0 then raise exception 'Adjustment would make stock negative'; end if;
  insert into public.merchant_stock(organization_id,location_id,product_id,quantity) values(p_organization_id,p_location_id,p_product_id,v_next)
  on conflict(organization_id,location_id,product_id) do update set quantity=excluded.quantity,updated_at=now();
  insert into public.merchant_stock_movements(organization_id,location_id,product_id,movement_type,quantity,note,created_by)
  values(p_organization_id,p_location_id,p_product_id,'adjustment',abs(p_delta),coalesce(p_note,'Manual stock adjustment'),v_user);
  insert into public.merchant_audit_logs(organization_id,actor_id,action,entity_type,entity_id,details)
  values(p_organization_id,v_user,'stock_adjusted','product',p_product_id::text,jsonb_build_object('location_id',p_location_id,'previous_quantity',v_current,'delta',p_delta,'new_quantity',v_next,'note',p_note));
  return jsonb_build_object('product_id',p_product_id,'previous_quantity',v_current,'delta',p_delta,'quantity',v_next);
end; $$;

create or replace function public.adjust_merchant_stock(p_organization_id uuid,p_location_id uuid,p_product_id uuid,p_delta numeric,p_note text default null)
returns jsonb language sql security invoker set search_path = '' as $$
select private.adjust_merchant_stock(p_organization_id,p_location_id,p_product_id,p_delta,p_note); $$;
revoke all on function public.adjust_merchant_stock(uuid,uuid,uuid,numeric,text) from public, anon;
grant execute on function public.adjust_merchant_stock(uuid,uuid,uuid,numeric,text) to authenticated;

create or replace function private.open_merchant_cash_session(p_organization_id uuid,p_opening_cash numeric default 0)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_role text; v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not private.is_merchant_member(p_organization_id) then raise exception 'Not a member of this merchant'; end if;
  select role into v_role from public.merchant_members where organization_id=p_organization_id and user_id=v_user and active=true;
  if v_role not in ('owner','admin','manager','cashier') then raise exception 'Role cannot open cash sessions'; end if;
  if coalesce(p_opening_cash,0)<0 then raise exception 'Opening cash cannot be negative'; end if;
  if not exists(select 1 from public.merchant_subscriptions s where s.organization_id=p_organization_id and s.status in ('trialing','active') and (s.status<>'trialing' or s.trial_ends_at>now()) and (s.current_period_end is null or s.current_period_end>now() or s.lifetime=true)) then raise exception 'Subscription is not active'; end if;
  insert into public.merchant_cash_sessions(organization_id,opened_by,opening_cash,status) values(p_organization_id,v_user,coalesce(p_opening_cash,0),'open') returning id into v_id;
  return jsonb_build_object('session_id',v_id,'opening_cash',coalesce(p_opening_cash,0),'status','open');
exception when unique_violation then raise exception 'A cash session is already open for this store';
end; $$;
create or replace function public.open_merchant_cash_session(p_organization_id uuid,p_opening_cash numeric default 0)
returns jsonb language sql security invoker set search_path = '' as $$ select private.open_merchant_cash_session(p_organization_id,p_opening_cash); $$;
revoke all on function public.open_merchant_cash_session(uuid,numeric) from public, anon;
grant execute on function public.open_merchant_cash_session(uuid,numeric) to authenticated;

create or replace function private.close_merchant_cash_session(p_organization_id uuid,p_session_id uuid,p_counted_cash numeric,p_notes text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_role text; v_session public.merchant_cash_sessions%rowtype; v_net numeric(14,2); v_expected numeric(14,2); v_difference numeric(14,2);
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not private.is_merchant_member(p_organization_id) then raise exception 'Not a member of this merchant'; end if;
  select role into v_role from public.merchant_members where organization_id=p_organization_id and user_id=v_user and active=true;
  if v_role not in ('owner','admin','manager') then raise exception 'Only a manager can close the daily cash session'; end if;
  if p_counted_cash is null or p_counted_cash<0 then raise exception 'Counted cash cannot be negative'; end if;
  select * into v_session from public.merchant_cash_sessions where id=p_session_id and organization_id=p_organization_id and status='open' for update;
  if not found then raise exception 'Open cash session not found'; end if;
  select coalesce(sum(case when direction='in' then amount else -amount end),0) into v_net from public.merchant_cash_movements where session_id=p_session_id and organization_id=p_organization_id;
  v_expected := round(v_session.opening_cash + v_net,2); v_difference := round(p_counted_cash-v_expected,2);
  update public.merchant_cash_sessions set status='closed',closed_by=v_user,closed_at=now(),counted_cash=p_counted_cash,expected_cash=v_expected,difference=v_difference,notes=p_notes where id=p_session_id;
  insert into public.merchant_audit_logs(organization_id,actor_id,action,entity_type,entity_id,details)
  values(p_organization_id,v_user,'cash_session_closed','cash_session',p_session_id::text,jsonb_build_object('expected_cash',v_expected,'counted_cash',p_counted_cash,'difference',v_difference));
  return jsonb_build_object('session_id',p_session_id,'expected_cash',v_expected,'counted_cash',p_counted_cash,'difference',v_difference);
end; $$;
create or replace function public.close_merchant_cash_session(p_organization_id uuid,p_session_id uuid,p_counted_cash numeric,p_notes text default null)
returns jsonb language sql security invoker set search_path = '' as $$ select private.close_merchant_cash_session(p_organization_id,p_session_id,p_counted_cash,p_notes); $$;
revoke all on function public.close_merchant_cash_session(uuid,uuid,numeric,text) from public, anon;
grant execute on function public.close_merchant_cash_session(uuid,uuid,numeric,text) to authenticated;

create or replace function private.record_merchant_cash_payment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_session_id uuid;
begin
  if new.payment_method <> 'cash' or coalesce(new.amount,0)<=0 then return new; end if;
  select id into v_session_id from public.merchant_cash_sessions where organization_id=new.organization_id and status='open' limit 1;
  if v_session_id is not null then
    insert into public.merchant_cash_movements(organization_id,session_id,sale_id,source_type,direction,amount,payment_method,reference,notes,created_by)
    values(new.organization_id,v_session_id,new.sale_id,'pos_sale','in',new.amount,'cash','POS payment',new.note,new.created_by);
  end if;
  return new;
end; $$;
drop trigger if exists merchant_payment_to_cash_movement on public.merchant_payments;
create trigger merchant_payment_to_cash_movement after insert on public.merchant_payments
for each row execute function private.record_merchant_cash_payment();
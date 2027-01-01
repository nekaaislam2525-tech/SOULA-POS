-- SOULA POS: wholesale distributor stock custody and manual internet top-up ledger.
-- Safe to re-run: objects are created idempotently and existing business data is preserved.

create table if not exists public.merchant_distributors (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.merchant_organizations(id) on delete cascade,
 name text not null, phone text, address text, vehicle text,
 active boolean not null default true,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create index if not exists merchant_distributors_org_idx on public.merchant_distributors(organization_id,active,name);

create table if not exists public.merchant_distributor_assignments (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.merchant_organizations(id) on delete cascade,
 distributor_id uuid not null references public.merchant_distributors(id) on delete restrict,
 location_id uuid not null references public.merchant_locations(id) on delete restrict,
 product_id uuid not null references public.merchant_products(id) on delete restrict,
 quantity_assigned numeric(14,3) not null check(quantity_assigned>0),
 quantity_remaining numeric(14,3) not null check(quantity_remaining>=0),
 unit_price numeric(14,2) not null check(unit_price>=0),
 status text not null default 'assigned' check(status in ('assigned','in_progress','completed','returned')),
 assigned_at timestamptz not null default now(), notes text,
 created_by uuid references auth.users(id) on delete set null
);
create index if not exists merchant_distributor_assignments_org_idx on public.merchant_distributor_assignments(organization_id,assigned_at desc);
create index if not exists merchant_distributor_assignments_distributor_idx on public.merchant_distributor_assignments(distributor_id,status);

create table if not exists public.merchant_distributor_sales (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.merchant_organizations(id) on delete cascade,
 distributor_id uuid not null references public.merchant_distributors(id) on delete restrict,
 assignment_id uuid not null references public.merchant_distributor_assignments(id) on delete restrict,
 product_id uuid not null references public.merchant_products(id) on delete restrict,
 quantity numeric(14,3) not null check(quantity>0),
 unit_price numeric(14,2) not null check(unit_price>=0),
 total numeric(14,2) not null check(total>=0),
 paid numeric(14,2) not null default 0 check(paid>=0 and paid<=total),
 customer_name text, notes text,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create index if not exists merchant_distributor_sales_org_idx on public.merchant_distributor_sales(organization_id,created_at desc);
create index if not exists merchant_distributor_sales_distributor_idx on public.merchant_distributor_sales(distributor_id,created_at desc);

alter table public.merchant_distributors enable row level security;
alter table public.merchant_distributor_assignments enable row level security;
alter table public.merchant_distributor_sales enable row level security;

drop policy if exists merchant_distributors_member_all on public.merchant_distributors;
create policy merchant_distributors_member_all on public.merchant_distributors for all to authenticated
 using (private.is_merchant_member(organization_id)) with check (private.is_merchant_member(organization_id));
drop policy if exists merchant_distributor_assignments_member_select on public.merchant_distributor_assignments;
create policy merchant_distributor_assignments_member_select on public.merchant_distributor_assignments for select to authenticated
 using (private.is_merchant_member(organization_id));
drop policy if exists merchant_distributor_sales_member_select on public.merchant_distributor_sales;
create policy merchant_distributor_sales_member_select on public.merchant_distributor_sales for select to authenticated
 using (private.is_merchant_member(organization_id));

grant select,insert,update on public.merchant_distributors to authenticated;
grant select on public.merchant_distributor_assignments,public.merchant_distributor_sales to authenticated;
grant select,insert,update on public.merchant_flexy_services to authenticated;
grant select,insert,update on public.merchant_flexy_transactions to authenticated;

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
 if not exists(select 1 from public.merchant_distributors d where d.id=p_distributor_id and d.organization_id=p_organization_id and d.active=true) then raise exception 'Distributor not found or inactive'; end if;
 if not exists(select 1 from public.merchant_products p where p.id=p_product_id and p.organization_id=p_organization_id and p.active=true) then raise exception 'Product not found or inactive'; end if;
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

create or replace function public.record_merchant_distributor_sale(
 p_organization_id uuid,p_assignment_id uuid,p_quantity numeric,p_unit_price numeric,
 p_paid numeric default 0,p_customer_name text default null,p_notes text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_role text; v_a record; v_sale uuid; v_total numeric(14,2);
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
 update public.merchant_distributor_assignments set quantity_remaining=quantity_remaining-p_quantity,
 status=case when quantity_remaining-p_quantity=0 then 'completed' else 'in_progress' end where id=p_assignment_id;
 return jsonb_build_object('sale_id',v_sale,'total',v_total,'paid',coalesce(p_paid,0),'remaining_quantity',v_a.quantity_remaining-p_quantity);
end $$;

create or replace function public.return_merchant_distributor_stock(p_organization_id uuid,p_assignment_id uuid,p_notes text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_role text; v_a record;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not private.is_merchant_member(p_organization_id) then raise exception 'Not a member of this merchant'; end if;
 select role into v_role from public.merchant_members where organization_id=p_organization_id and user_id=v_user and active=true;
 if v_role not in ('owner','admin','manager') then raise exception 'Only management can receive distributor returns'; end if;
 select * into v_a from public.merchant_distributor_assignments where id=p_assignment_id and organization_id=p_organization_id for update;
 if not found or v_a.quantity_remaining<=0 then raise exception 'No remaining quantity to return'; end if;
 insert into public.merchant_stock(organization_id,location_id,product_id,quantity)
 values(p_organization_id,v_a.location_id,v_a.product_id,v_a.quantity_remaining)
 on conflict(organization_id,location_id,product_id) do update
 set quantity=public.merchant_stock.quantity+excluded.quantity,updated_at=now();
 insert into public.merchant_stock_movements(organization_id,location_id,product_id,movement_type,quantity,note,created_by)
 values(p_organization_id,v_a.location_id,v_a.product_id,'return',v_a.quantity_remaining,'إرجاع من الموزع: '||coalesce(p_notes,''),v_user);
 update public.merchant_distributor_assignments set quantity_remaining=0,status='returned' where id=p_assignment_id;
 return jsonb_build_object('returned_quantity',v_a.quantity_remaining);
end $$;

revoke all on function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) from public,anon;
revoke all on function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) from public,anon;
revoke all on function public.return_merchant_distributor_stock(uuid,uuid,text) from public,anon;
grant execute on function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) to authenticated;
grant execute on function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) to authenticated;
grant execute on function public.return_merchant_distributor_stock(uuid,uuid,text) to authenticated;

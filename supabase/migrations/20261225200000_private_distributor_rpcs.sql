-- Keep privileged distributor operations in the non-exposed private schema.
-- On a fresh migration path, move the previously created SECURITY DEFINER RPCs.
do $$
begin
 if to_regprocedure('private.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text)') is null
    and to_regprocedure('public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text)') is not null then
  execute 'alter function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) set schema private';
 end if;
 if to_regprocedure('private.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text)') is null
    and to_regprocedure('public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text)') is not null then
  execute 'alter function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) set schema private';
 end if;
 if to_regprocedure('private.return_merchant_distributor_stock(uuid,uuid,text)') is null
    and to_regprocedure('public.return_merchant_distributor_stock(uuid,uuid,text)') is not null then
  execute 'alter function public.return_merchant_distributor_stock(uuid,uuid,text) set schema private';
 end if;
end $$;

create or replace function public.assign_merchant_stock_to_distributor(
 p_organization_id uuid,p_location_id uuid,p_distributor_id uuid,p_product_id uuid,
 p_quantity numeric,p_unit_price numeric,p_notes text default null
) returns jsonb language sql security invoker set search_path=''
as $$ select private.assign_merchant_stock_to_distributor(p_organization_id,p_location_id,p_distributor_id,p_product_id,p_quantity,p_unit_price,p_notes) $$;
create or replace function public.record_merchant_distributor_sale(
 p_organization_id uuid,p_assignment_id uuid,p_quantity numeric,p_unit_price numeric,
 p_paid numeric default 0,p_customer_name text default null,p_notes text default null
) returns jsonb language sql security invoker set search_path=''
as $$ select private.record_merchant_distributor_sale(p_organization_id,p_assignment_id,p_quantity,p_unit_price,p_paid,p_customer_name,p_notes) $$;
create or replace function public.return_merchant_distributor_stock(
 p_organization_id uuid,p_assignment_id uuid,p_notes text default null
) returns jsonb language sql security invoker set search_path=''
as $$ select private.return_merchant_distributor_stock(p_organization_id,p_assignment_id,p_notes) $$;

revoke all on function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) from public,anon;
revoke all on function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) from public,anon;
revoke all on function public.return_merchant_distributor_stock(uuid,uuid,text) from public,anon;
grant execute on function public.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) to authenticated;
grant execute on function public.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) to authenticated;
grant execute on function public.return_merchant_distributor_stock(uuid,uuid,text) to authenticated;

revoke all on function private.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) from public,anon;
revoke all on function private.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) from public,anon;
revoke all on function private.return_merchant_distributor_stock(uuid,uuid,text) from public,anon;
grant execute on function private.assign_merchant_stock_to_distributor(uuid,uuid,uuid,uuid,numeric,numeric,text) to authenticated;
grant execute on function private.record_merchant_distributor_sale(uuid,uuid,numeric,numeric,numeric,text,text) to authenticated;
grant execute on function private.return_merchant_distributor_stock(uuid,uuid,text) to authenticated;

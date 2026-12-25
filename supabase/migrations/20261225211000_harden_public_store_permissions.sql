-- Restrict anonymous access to public marketplace data and order submission only.
revoke all on table public.merchant_storefront_settings,public.merchant_online_listings,public.merchant_ads,public.merchant_store_orders from anon, public;
grant select on table public.merchant_storefront_settings,public.merchant_online_listings,public.merchant_ads to anon;
grant select,insert,update,delete on table public.merchant_storefront_settings,public.merchant_online_listings,public.merchant_ads to authenticated;
grant insert on table public.merchant_store_orders to anon;
grant select,insert,update on table public.merchant_store_orders to authenticated;

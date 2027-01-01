# SOULA POS DZ

Arabic-first commercial management and point-of-sale application for Algerian shops.

## Current upgrade branch

The `upgrade/soula-pos-pro` branch contains a refreshed responsive POS interface connected to the existing Supabase merchant schema. The original `main` branch is intentionally unchanged while this version is validated.

## Modules in this iteration

- Authenticated merchant access and organization membership checks
- Product search, editing, and CSV export
- POS cart and atomic sale creation through `create_merchant_sale`
- Stock visibility by active warehouse
- Sales history and printable receipts
- Customer and supplier records
- Expenses and reporting
- Purchase receiving through `receive_merchant_purchase`
- Cash-session opening and closing
- Arabic-first mobile layout with French direction toggle

## Data safety

- Uses the existing project `soula-pos-dz`; no schema or table recreation is performed by this branch.
- The browser uses only the Supabase publishable key.
- Never place a service-role/secret key in frontend code.
- Production database changes must be reviewed and tested separately.

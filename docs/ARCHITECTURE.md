# Architecture

## One rule: the database decides

```
Browser ──reads──> Supabase (row level security, views that hide costs)
   └──writes─> /api/rpc ──> input check (lib/actions.ts) ──> one Postgres function = one transaction
```

- Browser users have **read** access only. No role, including the owner, can insert, update or delete a row directly.
- Every change is a Postgres function `name(p jsonb, p_key uuid)`. It checks permission, validates, changes stock and accounts together, writes the audit log, and stores its result under `p_key`. The same key sent twice returns the first result, so double taps, retries and offline sync cannot duplicate anything.
- The secret key is used in three places only: first-run set-up, creating logins or setting passwords, and the daily job.

## Migrations

| File | Contents |
|---|---|
| `…100_schema` | Tables, constraints, indexes, append-only guards |
| `…200_engine` | Stock ledger, double-entry posting, numbering, audit, notifications |
| `…300_operations` | Items, purchasing, stock, production, equipment, expenses |
| `…400_commercial` | Pricing, orders, dispatch, invoices, payments, returns, quotations |
| `…500_reports` | Dashboard, reports, settings, staff, daily job |
| `…600_access` | Permissions, row level security, views, file storage rules, grants |
| `20270102000100_factory` | Process types, products and stages, bags (`production_jobs`), processed stock, containers, packing and repacking |
| `20270102000300_batches` | A day's batch shared between workers (`production_runs`), waiting bags, one sheet for the day's output |
| `20270102000400_bags` | Prices per bag with exact totals, and `opening_correct`, which replaces a wrong opening entry without touching profit. The size of a bag is the item's `item_unit_conversions` row for Bag |
| `20270102000200_pricing` | Pack sizes, prices below cost, standard costs, write-downs, tracing, factory views and reports |

The three 2027 files extend a live database. They add tables and columns, and change a few older functions in place with a temporary helper that stops if the text it expects is missing. They do not edit existing records.

## Two ledgers

`inventory_movements` and `financial_transactions` / `financial_entries` are append-only, enforced by triggers that also stop the service key. Balances are derived from them. Corrections are reversing entries.

- Raw materials and packaging: moving average cost per store.
- Processed stock (`item_type = processed`, account 1225): one lot per bag, at the bag's own cost. Daily output is valued at the input cost shared over what is expected, and corrected to the true cost when the bag is finished (`cost_adjustment`).
- Finished goods: actual cost per production lot; the earliest expiry leaves first. Packs carry the cost of the bulk they came from plus packaging.
- Stages are rows, not code: `product_stages` links a product to `process_types`, whose `fields` add extra boxes to forms.
- Batch cost = materials + packaging, shared between outputs by weight produced or by chosen percentages. Rounding differences go to the last output.
- Wages and fuel are ordinary expenses (Salaries, Fuel), chosen so that they are counted once. The database can still charge them to a batch (`batch_expense_add`); the screens no longer offer it, but keep showing it on batches that have it, and offer the matching expense category while account 2200 is not settled.
- Three costs are kept apart: actual (lots), standard (`standard_costs`, approved by a person, used for pricing only) and price (`product_prices`). Fixed salaries are never in any of them.
- Historic batch costs and prices are rows of their own and are never updated. A new price ends the old one.

### When money is recognised

| Event | Entry |
|---|---|
| Goods received | Stock / Supplier payable |
| Materials issued, batch approved | Work in progress, then Finished goods |
| Bag given out / daily output / finished | Work in progress, then Processed stock |
| Packing confirmed | Processed stock and Packaging, then Finished goods |
| Write-down approved | Stock write-downs (5300) / Stock |
| Batch labour and fuel | Work in progress / Batch costs payable |
| Invoice issued before dispatch | Customers owe / Goods owed to customers |
| Dispatch | Sale and cost of goods sold, together |
| Expense approved | Expense / Expenses payable |
| Payment | Bank or cash |

Expense categories carry a treatment. *Operating* reaches profit. *Production* settles costs already in a batch. *Purchase* settles a supplier. This is what stops one cost being counted twice.

## Automation

| When | What happens |
|---|---|
| Delivery received | Stock, average cost and supplier balance |
| Batch report approved | Finished lot, cost record, loss and cost-rise warnings |
| Order confirmed / dispatched / returned | Reserve / deduct and post sale / restock and credit |
| Stock falls to its warning level | Notice to people who see stock |
| Request decided | "Needs approval" notices clear for everyone |
| Daily job | Overdue invoices, maintenance, expiry, depreciation, monthly report |

## Permissions

`permissions` lists the codes, `role_permissions` maps them to roles, `user_permission_overrides` holds personal exceptions. `app.guard()` enforces them on writes, policies and `v_*` views on reads. Views return empty cost columns to anyone without `costs.view`. Pages check too, but only to avoid showing useless screens.

Tables with `business_id` are isolated per business. The app is used by one business; the isolation is defence in depth and lets tests run side by side.

## Offline

`public/sw.js` caches the app shell and never business data. Short lists (names, no costs or balances) and unsent entries are in IndexedDB, tied to the user. Only the five actions in `OFFLINE_ACTIONS` can wait on a phone.

## Reports

`lib/reports.ts` defines each report once. The screen, PDF and Excel file are built from that same object, so they cannot disagree.

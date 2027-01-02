# Testing report

Run on 2 January 2027 against a production build and a local Supabase (Postgres 17, Auth, Storage).

| Check | Result |
|---|---|
| Database workflow, security and integrity tests, and unit tests (`npm test`) | 77 of 77 passed |
| Browser tests (`npm run test:e2e`) | 36 tests passed. On the last full run one (saving a logo) timed out while eight tests shared the machine, and passed when run again |
| Page crawl before the factory update: owner and all 8 demo staff roles, desktop or phone width | About 60 to 95 pages per role. No errors, broken pages or sideways scrolling |
| Types, lint, production build | Clean |
| Known vulnerabilities (`npm audit`) | 0 |
| Books after four months of demo trading | Debits equal credits; stock value equals the stock accounts; no negative stock |

## What the tests cover

**Your worked example, through the real screens.** 100 kg of beans for ₦100,000 becomes 75 packs at ₦1,600 each. A 25% markup gives ₦2,000. Selling 10 shows ₦20,000 of sales and ₦4,000 profit on the dashboard and the profit report.

**Stock and money.** Transport shared into cost, part deliveries, unit conversion, several products from one batch, separate batch costs, oldest expiry sold first, reversals, returns, deposits, overpayments, transfers, counts, depreciation, closed months. After each sequence the tests compare the accounts with stock, invoices, purchases and expenses.

**No duplicates.** The same request sent twice, including at the same moment, acts once. Simultaneous withdrawals cannot take stock below zero.

**Access.** Signed-out visitors get nothing and cannot register. Staff cannot open pages, reports, exports or costs outside their role, or raise their own access. Nobody can write to tables directly, and ledgers cannot be edited even with the service key. Blocking a person takes effect at once. Files open only for people allowed to see them.

**App.** First-run set-up, sign-in, password reset by email, staff creation, approvals between two people, uploads, logo, PDF and Excel files, and work recorded offline and sent once.

**Factory.** The eleven scenarios of the production specification: a 50 kg bag picked over several days, several workers at once, 50 kg packed as 5 × 5 kg and 10 × 2 kg and later 25 × 1 kg, packaging stock, weighted average cost, pack costs, one new price for every batch, 100 packs costing ₦2,000 sold at ₦1,700 showing ₦30,000 lost, 100 litres bottled with 30 left, several stages, and repeated or impossible entries refused. The main path is also clicked through in a browser, including a picker who sees only their own bag.

**Updating a business that already trades.** The two new database files were run on a copy with four months of sample trading. Every existing sale, purchase, price, stock balance and ledger entry was identical before and after.

## Problems found by testing and fixed

- The sign-in check blocked the first-run set-up request, so the owner account could not be created.
- Adding a supplier or customer from inside another form did not save.
- "Needs approval" notices stayed unread after the request was decided.
- The monthly report notice did not open that month.
- Pick lists stopped at 1,000 records.

## Not tested

- A real Supabase or Vercel project. Work through the checklist in [DEPLOYMENT.md](DEPLOYMENT.md) after deploying.
- Real phones, iPhone Safari and Firefox. Tests used Chromium, with phone screen sizes.
- Delivery through a real email provider. Reset emails were tested with a local mail catcher.
- The phone share sheet and WhatsApp hand-off. The buttons use standard browser features that automated tests cannot complete.
- Many people using it at the same time, or years of data.

## Known limits

- No VAT or other tax calculation. Ask your accountant whether you must charge VAT before relying on these invoices.
- The books are in naira. Quotations and invoices can also show an approximate foreign total.
- Unpaid invoices and supplier debts from before you start cannot be imported.
- Notifications appear inside the app only.
- Offline work covers five tasks: expenses, damaged stock, starting a batch, a bag's daily output and taking an order.
- Product costs leave out wages, fuel and other overheads on purpose. A method that shares them into the product is not built.
- "Other costs" on a pack size guide the price only. They are not posted to the accounts.
- Product pictures for the price list must be JPG or PNG.

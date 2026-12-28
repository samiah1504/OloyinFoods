# Administrator guide

## Before you start using it

Do these in order. Everything is under **Settings** and the module pages.

1. **Settings > Business.** Logo, address, bank details and days to pay. These print on invoices.
2. **Settings > Approvals and alerts.** Decide what needs approval: purchases (all, or only above an amount), production reports and stock changes. Set the warnings for production loss, cost rises and count differences.
3. **Settings > Document numbers.** Set prefixes and next numbers before the first invoice.
4. **Settings > Stores, units and categories.** Add your real stores. Rename the main one.
5. **Raw materials, Packaging, Finished products.** Add each item with its unit and a "warn me below" level. For bags, open the item and add "1 bag = 50 kg".
6. **Opening stock.** Type the quantity you have and its price while adding the item. For an item already added with no stock yet, use Edit, or choose Record a stock change > Opening stock, with quantity and cost per unit.
7. **Equipment.** Add machines you already own, choosing "We already owned it", with any value already lost to wear.
8. **Accounts.** Record owner's money in, matching what is in each bank and cash account today.
9. **Production > Recipes.** What one unit of each product uses. New batches fill themselves in from this.
10. **Selling prices.** Type them while adding the product, or later with Edit. Costs & prices can work out a price from the cost.
11. **Staff.** Add people, give each a login and a role.

Unpaid invoices and supplier debts from before you started cannot be imported as a list. Keep them outside the app until they are settled, or ask your accountant how to record them as one opening entry.

## Roles

| Role | Can do |
|---|---|
| Owner | Everything. Cannot be restricted |
| General Manager | Runs operations and approvals. No financial reports or accounts |
| Factory Manager | Production, stock, equipment, approvals for both |
| Procurement Officer | Suppliers, purchases and receiving |
| Storekeeper | Stock, receiving, dispatch. Never sees costs |
| Production Supervisor | Creates batches and submits production reports |
| Production Staff | Sees batches, submits expenses |
| Sales Officer | Customers, orders, quotations, invoices, payments |
| Accountant | Expenses, payments, accounts, financial reports |
| Logistics Officer | Dispatch and delivery |

Change a role under Staff > Roles and access, or give one person an exception on their own page. Nobody can grant access they do not have. Turning **Active** off blocks the login at once and keeps their records.

## How the work flows

- **Buying:** Record purchase > approve > Receive delivery > Pay supplier. Stock rises only when goods are received. Transport is shared into the cost of each item.
- **Making:** New batch > Issue materials > Submit production report > approve. Approval adds finished stock at its true cost.
- **Selling:** Order > Confirm (reserves stock) > Dispatch (stock leaves, sale is counted) > Invoice > Receive payment. A quotation can be turned into an invoice in one step.
- **Spending:** Staff submit an expense with a photo of the receipt > you approve, reject or ask a question > it is paid.

### Wages, fuel and packaging

- **Everyone's pay**, factory workers and managers alike: Expenses > Salaries.
- **Fuel:** Expenses > Fuel.
- **Packaging, beans, yam and other materials:** Purchases, never Expenses.

Product cost is materials and packaging only, so nothing is counted twice. Leave room for wages and fuel when you set prices, and check Profit and loss every month.

If an older batch had wages or fuel added to it, **Accounts** shows an amount still to settle. If those wages were entered under Salaries or Fuel, use **Clear the difference** there.

### Correcting mistakes

Nothing financial can be deleted. Use **Reverse**, **Void**, **Cancel** or **Record return**. Both the mistake and the correction stay in the records.

## Every month

1. Submit and approve the month's expenses.
2. Count stock (Stock counts > Start a count).
3. Reports > Profit and loss, Cash flow, Business position. Download PDF or Excel.
4. Accounts > Month end > Close month. Nobody can then add entries to that month. Only the owner can reopen it.

The top of the **Dashboard** shows available cash, net profit, inventory value and equipment value, with the change over the period you choose. **Reports > Profit and loss** lists where the profit went.

**Profit is not cash.** Profit counts a sale when goods leave. Cash flow counts money when it moves.

## Working without internet

With the app installed and opened once online, staff can still submit an expense, report damaged stock, start a batch and take an order. Entries wait on that phone and are sent once when the connection returns. Approvals, payments, invoices and dispatch need internet, because two people acting on old information could spend the same money or stock twice.

If an entry cannot be saved (for example, the stock has gone), it stays in **Offline entries** with the reason. Signing out keeps unsent work on the phone for that person only.

## Notifications

They appear in the app under the bell. Each person chooses which kinds they get in Profile. The app does not send alerts by SMS, WhatsApp, email or phone push.

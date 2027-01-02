# Administrator guide

## Before you start using it

Do these in order. Everything is under **Settings** and the module pages.

1. **Settings > Business.** Logo, address, bank details and days to pay. These print on invoices.
2. **Settings > Approvals and alerts.** Decide what needs approval: purchases (all, or only above an amount), production reports and stock changes. Set the warnings for production loss, cost rises and count differences.
3. **Settings > Document numbers.** Set prefixes and next numbers before the first invoice.
4. **Settings > Stores, units and categories.** Add your real stores. Rename the main one.
5. **Raw materials, Packaging, Finished products.** Add each item with its unit and a "warn me below" level. For bags, open the item and add "1 bag = 50 kg".
6. **Opening stock.** Type the quantity you have and its price while adding the item. For a raw material bought in bags, choose In bags, say how much is in one bag, then type the number of bags and the price of **one** bag; the app works out the kilograms. If an opening entry was wrong, open the item and use **Correct opening stock**. It shows no loss and keeps the old entry in the history, but it works only while none of that stock has been used. For an item already added with no stock yet, use Edit, or choose Record a stock change > Opening stock, with quantity and cost per unit.
7. **Equipment.** Add machines you already own, choosing "We already owned it", with any value already lost to wear.
8. **Accounts.** Record owner's money in, matching what is in each bank and cash account today.
9. **Production > Products and stages.** Add what you make: what it is made from, and the steps before packing. Picked beans has one step, Picking. Palm oil has none.
10. **Prices.** Open a product and add only the pack sizes you sell, with the bag and label each one uses. Then set a price.
11. **Production > Recipe batches > Recipes.** Only for products that mix several materials in one go.
12. **Staff.** Add people, give each a login and a role.

Unpaid invoices and supplier debts from before you started cannot be imported as a list. Keep them outside the app until they are settled, or ask your accountant how to record them as one opening entry.

## Roles

| Role | Can do |
|---|---|
| Owner | Everything. Cannot be restricted |
| General Manager | Runs operations and approvals. No financial reports or accounts |
| Factory Manager | Products and stages, production, packing, stock, equipment, approvals for production and stock |
| Procurement Officer | Suppliers, purchases and receiving |
| Storekeeper | Stock, receiving, dispatch. Never sees costs |
| Production Supervisor | Starts batches and assigns workers, records output and packing, sees production reports |
| Production Staff | Sees and records output on their own work only, submits expenses. Never sees costs |
| Sales Officer | Customers, orders, quotations, invoices, payments |
| Accountant | Expenses, payments, accounts, financial reports |
| Logistics Officer | Dispatch and delivery |

Change a role under Staff > Roles and access, or give one person an exception on their own page. Nobody can grant access they do not have. Turning **Active** off blocks the login at once and keeps their records.

## How the work flows

- **Buying:** Record purchase > approve > Receive delivery > Pay supplier. Stock rises only when goods are received. Transport is shared into the cost of each item.
- **Making:** Start production > choose the product > say how much is coming out today > share it between the workers. It becomes one batch, and the material leaves the store at once.
  - *Picking* is counted in bags. Worker A can take 5 and worker B 5. Each starts one bag, and the next opens when it is finished, so every bag keeps its own yield.
  - *Grinding, frying and other work* is shared in kilograms or bags, and everybody starts at once.
  - Open the batch and press **Record today's output** to enter everybody's output on one sheet. Press **Finish** when a bag or a worker's share is done.
  - **Move** gives a bag nobody has started to another worker. **Put back** returns untouched material to the store.
- **Packing:** Packing > Pack stock. Type how many of each size. What is left stays in bulk, and you can pack more another day. Repack opens packs to make other sizes.
- **Recipe batches:** New batch > Issue materials > Submit production report > approve. Approval adds finished stock at its true cost.
- **Selling:** Order > Confirm (reserves stock) > Dispatch (stock leaves, sale is counted) > Invoice > Receive payment. A quotation can be turned into an invoice in one step.
- **Spending:** Staff submit an expense with a photo of the receipt > you approve, reject or ask a question > it is paid.

### Wages, fuel and packaging

- **Everyone's pay**, factory workers and managers alike: Expenses > Salaries.
- **Fuel:** Expenses > Fuel.
- **Packaging, beans, yam and other materials:** Purchases, never Expenses.

A direct cost of one bag, such as a grinding fee, can be added on that bag with **Add a cost**. Use it instead of Expenses, or the cost is counted twice.

Product cost is materials, packaging and such direct costs, so nothing is counted twice. Leave room for wages and fuel when you set prices, and check Profit and loss every month.

If an older batch had wages or fuel added to it, **Accounts** shows an amount still to settle. If those wages were entered under Salaries or Fuel, use **Clear the difference** there.

### Costs and prices are separate

- **Product costs** shows what one kilogram or litre really cost: total cost divided by total output, over the period you choose. Approve a figure and prices are worked out from it until you approve another. Nothing changes by itself.
- **Prices** holds one price for each pack size. A new price covers every pack you have and every pack you make later, in all stores. Old orders and invoices keep the price they had.
- **Markup** is a percentage added to the cost. **Margin** is the share of the price that is profit.
- **Selling below cost** is allowed. The app shows the loss, asks for a reason and a yes, and keeps both in the price history. The cost of the stock does not change, so the loss shows in profit when the packs are sold.
- **Write-downs** (under Prices) record a fall in the value of stock before it is sold. They need approval. Ask your accountant first.
- "Other costs" on a pack size help you set the price only. They do not change what the stock is worth and are not recorded as money spent.
- **Price list PDF** makes a list for customers with today's prices. It never shows costs. Add a picture of a product under Products and stages.

### Correcting mistakes

A wrong day's output can be crossed out while the bag is open. A wrong packing can be reversed while the packs are still in the store.

Nothing financial can be deleted. Use **Reverse**, **Void**, **Cancel** or **Record return**. Both the mistake and the correction stay in the records.

## Every month

1. Submit and approve the month's expenses.
2. Count stock (Stock counts > Start a count).
3. Reports > Profit and loss, Cash flow, Business position. Download PDF or Excel.
4. Accounts > Month end > Close month. Nobody can then add entries to that month. Only the owner can reopen it.

The top of the **Dashboard** shows available cash, net profit, inventory value and equipment value, with the change over the period you choose. **Reports > Profit and loss** lists where the profit went.

**Profit is not cash.** Profit counts a sale when goods leave. Cash flow counts money when it moves.

## Working without internet

With the app installed and opened once online, staff can still submit an expense, report damaged stock, start a batch, record a bag's output and take an order. Entries wait on that phone and are sent once when the connection returns. Approvals, payments, invoices and dispatch need internet, because two people acting on old information could spend the same money or stock twice.

If an entry cannot be saved (for example, the stock has gone), it stays in **Offline entries** with the reason. Signing out keeps unsent work on the phone for that person only.

## Notifications

They appear in the app under the bell. Each person chooses which kinds they get in Profile. The app does not send alerts by SMS, WhatsApp, email or phone push.

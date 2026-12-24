export type NavItem = { href: string; label: string; icon: string; perms: string[]; /** plain wording for the staff home screen */ task?: string };
export const NAV: { group: string; items: NavItem[] }[] = [
  { group: "", items: [
    { href: "/dashboard", label: "Dashboard", icon: "gauge", perms: ["dashboard.view"] },
    { href: "/home", label: "Home", icon: "home", perms: [] },
    { href: "/approvals", label: "Approvals", icon: "check", perms: ["purchases.approve", "production.approve", "expenses.approve", "inventory.approve"], task: "Approve requests" },
  ] },
  { group: "Buying", items: [
    { href: "/purchases", label: "Purchases", icon: "cart", perms: ["purchases.view", "purchases.create", "purchases.receive", "purchases.pay"], task: "Purchases and deliveries" },
    { href: "/suppliers", label: "Suppliers", icon: "truck", perms: ["suppliers.view", "suppliers.manage"] },
  ] },
  { group: "Factory", items: [
    { href: "/production", label: "Production", icon: "factory", perms: ["production.view", "production.manage"], task: "Production batches" },
    { href: "/inventory/raw-materials", label: "Raw materials", icon: "wheat", perms: ["inventory.view"], task: "Raw materials" },
    { href: "/inventory/packaging", label: "Packaging", icon: "box", perms: ["inventory.view"], task: "Packaging" },
    { href: "/inventory/finished-products", label: "Finished products", icon: "package", perms: ["inventory.view", "sales.view"], task: "Finished products" },
    { href: "/inventory/adjustments", label: "Stock changes", icon: "swap", perms: ["inventory.view", "inventory.adjust"], task: "Damage, transfers and history" },
    { href: "/inventory/counts", label: "Stock counts", icon: "clipboard", perms: ["inventory.adjust", "inventory.approve"], task: "Count stock" },
    { href: "/assets", label: "Equipment", icon: "wrench", perms: ["assets.view", "assets.manage"], task: "Equipment and repairs" },
  ] },
  { group: "Selling", items: [
    { href: "/orders", label: "Orders", icon: "bag", perms: ["sales.view", "sales.dispatch"], task: "Orders" },
    { href: "/invoices", label: "Invoices", icon: "receipt", perms: ["invoices.view"], task: "Invoices" },
    { href: "/quotations", label: "Quotations", icon: "file", perms: ["invoices.view"] },
    { href: "/customers", label: "Customers", icon: "users", perms: ["customers.view"], task: "Customers" },
    { href: "/costing", label: "Costs & prices", icon: "tag", perms: ["costs.view", "pricing.view"], task: "Prices" },
  ] },
  { group: "Money", items: [
    { href: "/expenses", label: "Expenses", icon: "wallet", perms: ["expenses.submit", "expenses.view"], task: "My expenses" },
    { href: "/finance", label: "Accounts", icon: "bank", perms: ["finance.view"] },
    { href: "/reports", label: "Reports", icon: "chart", perms: ["reports.operations", "reports.financial"] },
  ] },
  { group: "Business", items: [
    { href: "/staff", label: "Staff", icon: "badge", perms: ["staff.view", "staff.manage"] },
    { href: "/activity", label: "Activity log", icon: "history", perms: ["audit.view"] },
    { href: "/settings", label: "Settings", icon: "gear", perms: ["settings.manage"] },
  ] },
];
export const visibleNav = (perms: string[]) => {
  const ok = (i: NavItem) => (i.href === "/home" ? !perms.includes("dashboard.view") : !i.perms.length || i.perms.some((p) => perms.includes(p)));
  return NAV.map((g) => ({ ...g, items: g.items.filter(ok) })).filter((g) => g.items.length);
};

import type { Metadata } from "next";
import { money } from "@/lib/format";
import { ActionForm } from "@/components/forms";
import { PageHeader } from "@/components/ui";
import { METHODS, options, pick, rows } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Submit expense" };
export default async function Page() {
  const me = await requireMe("expenses.submit"), [every, depts, buys, [owed]] = await Promise.all([rows("expense_categories", { is_active: true }, "sort"), pick("departments", { is_active: true }), can(me, "purchases.view", "purchases.pay") ? rows("v_purchases", { status: ["approved", "partially_received", "received", "closed"] }, "created_at", false, 200) : [], rows("v_accounts", { code: "2200" })]);
  // Offered only while an older batch still has wages or fuel in its cost waiting to be matched
  const cats = every.filter((c) => c.treatment !== "production" || Number(owed?.balance ?? 0) < -0.01 || Number(owed?.balance ?? 0) > 0.01);
  const linked = cats.filter((c) => c.treatment === "purchase"), prod = cats.filter((c) => c.treatment === "production"), shown = buys.length ? cats : cats.filter((c) => c.treatment !== "purchase"), owing = buys.filter((b) => b.balance === null || b.balance > 0);
  return <><PageHeader title="Submit expense" sub="It counts in the accounts only after a manager approves it." back={{ href: "/expenses", label: "Expenses" }} /><div className="card max-w-2xl p-4 sm:p-5"><ActionForm action="expense_create" submit="Submit expense" success="Expense submitted." label="Expense" to="/expenses/{id}" fields={[
    { name: "description", label: "What was it for?", required: true }, { name: "amount", label: "Amount", type: "money", required: true, half: true }, { name: "category_id", label: "Category", type: "select", options: options(shown), required: true, half: true },
    ...(owing.length ? [{ name: "purchase_id", label: "Which purchase does it pay for?", type: "search" as const, required: true, showIf: { field: "category_id", in: linked.map((c) => c.id) }, options: owing.map((b) => ({ value: b.id, label: `${b.purchase_no}, ${b.supplier}`, hint: b.balance === null ? b.items : `${money(b.balance)} left to pay` })) }] : []),
    ...(prod.length ? [{ name: "charged_to_production", label: "This cost is already in a production batch", type: "check" as const, value: true, showIf: { field: "category_id", in: prod.map((c) => c.id) }, hint: "Only for older batches that had wages or fuel added to them. Otherwise choose Salaries or Fuel." }] : []),
    { name: "expense_date", label: "Date", type: "date", value: me.today, required: true, half: true }, { name: "department_id", label: "Department", type: "select", options: depts, half: true }, { name: "payee", label: "Paid to", half: true }, { name: "payment_method", label: "How it was or will be paid", type: "select", options: METHODS, half: true }, { name: "attachments", label: "Attach receipt", type: "files" }]} /></div></>;
}

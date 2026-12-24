import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, words } from "@/lib/format";
import { list, pick } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Expenses" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("expenses.submit", "expenses.view", "expenses.approve", "expenses.pay"), sp = await searchParams, all = can(me, "expenses.view", "expenses.approve", "expenses.pay"), [r, cats, depts] = await Promise.all([list("v_expenses", sp, { search: ["description", "expense_no", "payee", "submitted_by_name"], filters: ["status", "payment_status", "category_id", "department_id"], order: "created_at", dateCol: "expense_date" }), pick("expense_categories"), pick("departments")]);
  return <><PageHeader title={all ? "Expenses" : "My expenses"} actions={can(me, "expenses.submit") && <Link href="/expenses/new" className="btn btn-primary">Submit expense</Link>} />
    <Card flush><Filters search="Search expenses" dates selects={[{ name: "status", label: "Status", options: ["pending", "clarification", "approved", "rejected", "cancelled"].map((v) => ({ value: v, label: v === "clarification" ? "Needs reply" : words(v) })) }, { name: "payment_status", label: "Payment", options: [{ value: "unpaid", label: "Unpaid" }, { value: "part_paid", label: "Part paid" }, { value: "paid", label: "Paid" }] }, { name: "category_id", label: "Category", options: cats }, ...(all ? [{ name: "department_id", label: "Department", options: depts }] : [])]} />
      <DataTable rows={r.rows} href={(x) => `/expenses/${x.id}`} empty={<Empty title="No expenses found" />} cols={[{ key: "description", label: "Expense", m: "title" }, { key: "expense_no", label: "Number", m: "hide" }, { key: "category", label: "Category" }, { key: "expense_date", label: "Date", cell: (x) => date(x.expense_date) }, ...(all ? [{ key: "submitted_by_name", label: "From" }] : []), { key: "receipts", label: "Receipt", cell: (x) => (x.receipts > 0 ? "Attached" : "None"), m: "hide" }, { key: "status", label: "Status", cell: (x) => <span className="flex flex-wrap gap-1"><Badge s={x.status} />{x.status === "approved" && <Badge s={x.payment_status} />}</span> }, { key: "amount", label: "Amount", num: true, m: "side", cell: (x) => money(x.amount) }]} /><Pager {...r} sp={sp} /></Card></>;
}

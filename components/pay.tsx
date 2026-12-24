import { METHODS, options } from "@/lib/list";
import type { Row } from "@/lib/types";
import { ActionButton } from "./forms";
export function PayButton({ target, balance, cash, today, label = "Receive payment", primary }: { target: Record<string, string>; balance?: number; cash: Row[]; today: string; label?: string; primary?: boolean }) {
  return <ActionButton button={label} variant={primary ? "btn-primary" : "btn-plain"} action="payment_receive" fixed={target} submit="Record payment" success="Payment recorded." fields={[{ name: "amount", label: "Amount received", type: "money", required: true, max: balance }, { name: "account_id", label: "Paid into", type: "select", required: true, options: options(cash), half: true }, { name: "payment_method", label: "Method", type: "select", options: METHODS, value: "Transfer", half: true }, { name: "payment_date", label: "Date", type: "date", value: today, required: true, half: true }, { name: "reference", label: "Reference", half: true, hint: "Stops the same transfer being recorded twice." }, { name: "attachments", label: "Attach proof", type: "files" }]} />;
}

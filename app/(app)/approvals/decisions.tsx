import { ActionButton, RunButton } from "@/components/forms";
export function Reject({ id }: { id: string }) {
  return <span className="flex flex-wrap gap-2"><RunButton action="expense_decide" payload={{ id, action: "approved" }} variant="btn-primary" success="Expense approved.">Approve</RunButton>
    <ActionButton button="Ask a question" action="expense_decide" fixed={{ id, action: "clarification" }} fields={[{ name: "note", label: "What do you need to know?", type: "textarea", required: true }]} submit="Send question" success="Question sent." />
    <ActionButton button="Reject" action="expense_decide" fixed={{ id, action: "rejected" }} fields={[{ name: "note", label: "Reason", type: "textarea", required: true }]} submit="Reject expense" danger success="Expense rejected." /></span>;
}

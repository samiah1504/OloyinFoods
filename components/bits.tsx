import { Paperclip } from "lucide-react";
import { rows } from "@/lib/list";
import { dateTime } from "@/lib/format";
import { ActionButton, RunButton } from "./forms";
import type { ActionName } from "@/lib/actions";

export async function Attachments({ type, id }: { type: string; id: string }) {
  const a = await rows("attachments", { entity_type: type, entity_id: id }, "created_at");
  if (!a.length) return null;
  return <ul className="space-y-2">{a.map((f) => <li key={f.id}><a className="link inline-flex items-center gap-2 text-sm" href={`/api/files?path=${encodeURIComponent(f.path)}`} target="_blank" rel="noopener"><Paperclip className="size-4" aria-hidden />{f.file_name}</a></li>)}</ul>;
}
export async function Timeline({ entity, id }: { entity: string; id: string }) {
  const a = await rows("v_audit", { entity_type: entity, entity_id: id }, "id", false, 30);
  if (!a.length) return null;
  return <section className="card p-4 sm:p-5"><h2 className="mb-3 text-base font-semibold">Activity</h2><ol className="space-y-3 text-sm">{a.map((x) => <li key={x.id}><div>{x.summary}</div><div className="text-ink-2">{x.staff}, {dateTime(x.created_at)}</div></li>)}</ol></section>;
}
/** The same approve / decline pair wherever something waits for a decision. */
export function Decide({ action, id, approve = "Approve", decline = "Reject", declineSub }: { action: ActionName; id: string; approve?: string; decline?: string; declineSub?: string }) {
  return <><RunButton action={action} payload={{ id, approve: true }} variant="btn-primary" success="Approved.">{approve}</RunButton><ActionButton button={decline} sub={declineSub} action={action} fixed={{ id, approve: false }} fields={[{ name: "note", label: "Reason", type: "textarea", required: true }]} submit={decline} danger success="Done. The staff member has been told." /></>;
}
export function Reason({ button, action, id, title, sub, success, name = "id" }: { button: string; action: ActionName; id: string; title?: string; sub?: string; success: string; name?: string }) {
  return <ActionButton button={button} title={title} sub={sub} action={action} fixed={{ [name]: id }} fields={[{ name: "reason", label: "Reason", type: "textarea", required: true }]} submit={button} danger success={success} />;
}

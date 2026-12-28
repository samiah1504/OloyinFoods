import { NextResponse, type NextRequest } from "next/server";
import writeExcel, { type SheetData } from "write-excel-file/node";
import { date, dateTime, month } from "@/lib/format";
import { loadReport } from "@/lib/load-report";
import { reportDoc } from "@/lib/pdf";
import { isNum, mayRead, type Kind } from "@/lib/reports";
import { getMe } from "@/lib/session";
import type { Row } from "@/lib/types";
export const runtime = "nodejs";

const FORMAT: Partial<Record<Kind, string>> = { money: '#,##0.00;[Red]-#,##0.00', qty: "#,##0.####", int: "#,##0", pct: '0.0"%"' };
// Text a person typed must stay text: a leading = + - @ could run as a formula in some spreadsheet programs
const safe = (v: string) => (/^[=+\-@\t\r]/.test(v) ? "'" + v : v);
const cell = (v: unknown, kind: Kind = "text", bold = false) => {
  const b = bold ? { fontWeight: "bold" as const } : {};
  if (v === null || v === undefined || v === "") return null;
  if (isNum(kind)) return { value: Number(v), type: Number, format: FORMAT[kind], ...b };
  return { value: kind === "date" ? date(String(v)) : kind === "month" ? month(String(v)) : safe(String(v)), type: String, ...b };
};

export async function GET(request: NextRequest, { params }: { params: Promise<{ type: string }> }) {
  const { type } = await params, me = await getMe(), q = Object.fromEntries(request.nextUrl.searchParams);
  if (!me || !mayRead(type, me.permissions)) return new NextResponse("You do not have access to this report.", { status: 403 });
  const { report: r, range } = await loadReport(type, q, me), name = `${type}-${range.from}-to-${range.to}`, head = { "Cache-Control": "private, no-store" };
  if (q.format === "xlsx") {
    const h = (x: string, right = false) => ({ value: x, type: String, fontWeight: "bold" as const, backgroundColor: "#0a3d14", textColor: "#ffffff", align: right ? ("right" as const) : ("left" as const) });
    const summary: SheetData = [[{ value: r.title, type: String, fontWeight: "bold", fontSize: 16 }], [{ value: safe(me.business.name), type: String }], [{ value: `${date(range.from)} to ${date(range.to)}`, type: String }], [], [h("Summary"), h("Value", true)], ...r.stats.map((x) => [cell(x.label), cell(x.value, x.kind)])] as SheetData;
    const used = new Set<string>(["Summary"]), sheet = (t: string) => { let n = t.replace(/[[\]*?:/\\]/g, " ").slice(0, 28), i = 2; while (used.has(n)) n = `${t.slice(0, 25)} ${i++}`; used.add(n); return n; };
    const file = await writeExcel([{ data: summary, sheet: "Summary", columns: [{ width: 32 }, { width: 22 }] }, ...r.sections.map((x) => ({ sheet: sheet(x.title), stickyRowsCount: 1, columns: x.cols.map((c, i) => ({ width: i === 0 ? 32 : isNum(c.kind) ? 17 : 20 })), data: [x.cols.map((c) => h(c.label + (c.kind === "money" ? " (₦)" : ""), isNum(c.kind))), ...x.rows.map((row: Row) => x.cols.map((c) => cell(row[c.key], c.kind, row.strong))), ...(x.total ? [x.cols.map((c) => cell(x.total![c.key], c.kind, true))] : [])] as SheetData }))]).toBuffer();
    return new NextResponse(new Uint8Array(file), { headers: { ...head, "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "Content-Disposition": `attachment; filename="${name}.xlsx"` } });
  }
  const pdf = await reportDoc({ r, biz: me.business.name, from: range.from, to: range.to, at: dateTime(new Date().toISOString()) });
  return new NextResponse(new Uint8Array(pdf), { headers: { ...head, "Content-Type": "application/pdf", "Content-Disposition": `attachment; filename="${name}.pdf"` } });
}

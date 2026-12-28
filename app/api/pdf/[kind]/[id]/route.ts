import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { NextResponse, type NextRequest } from "next/server";
import { row, rows } from "@/lib/list";
import { saleDoc } from "@/lib/pdf";
import { can, getMe } from "@/lib/session";
import { db } from "@/lib/supabase/server";
export const runtime = "nodejs";

export async function GET(request: NextRequest, { params }: { params: Promise<{ kind: string; id: string }> }) {
  const { kind, id } = await params, me = await getMe();
  if (!me || !can(me, "invoices.view")) return new NextResponse("You do not have access to this document.", { status: 403 });
  if (kind !== "invoice" && kind !== "quotation") return new NextResponse("Not found.", { status: 404 });
  const doc = await row(kind === "invoice" ? "v_invoices" : "v_quotations", id);
  if (!doc) return new NextResponse("Not found.", { status: 404 });
  const [[biz], raw, stock] = await Promise.all([rows("businesses", {}, undefined, true, 1), rows(kind === "invoice" ? "invoice_items" : "quotation_items", { [`${kind}_id`]: id }), kind === "quotation" ? rows("v_stock", { item_type: "finished_good" }, undefined, true, 1000) : []]);
  const by = Object.fromEntries(stock.map((x) => [x.id, x])), items = kind === "invoice" ? raw : raw.map((i) => ({ ...i, description: by[i.item_id]?.name ?? "Product", unit_code: by[i.item_id]?.unit }));
  let logo; // a missing logo must never stop an invoice from being sent
  if (biz.logo_path) { const { data } = await (await db()).storage.from("documents").download(biz.logo_path); if (data) logo = { data: Buffer.from(await data.arrayBuffer()), format: (biz.logo_path.endsWith(".png") ? "png" : "jpg") as "png" | "jpg" }; }
  // The brand logo prints until another one is uploaded in Settings
  if (!logo) { const data = await readFile(join(process.cwd(), "assets/logo.png")).catch(() => null); if (data) logo = { data, format: "png" as const }; }
  let pdf;
  try { pdf = await saleDoc({ kind, biz, doc, items, logo }); } catch (e) { if (!logo) throw e; console.error("logo could not be drawn", e); pdf = await saleDoc({ kind, biz, doc, items }); }
  const name = (kind === "invoice" ? doc.invoice_no : doc.quotation_no).replace(/[^\w.-]/g, "_");
  return new NextResponse(new Uint8Array(pdf), { headers: { "Content-Type": "application/pdf", "Cache-Control": "private, no-store", "Content-Disposition": `${request.nextUrl.searchParams.has("download") ? "attachment" : "inline"}; filename="${name}.pdf"` } });
}

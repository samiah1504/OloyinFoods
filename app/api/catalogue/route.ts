import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { NextResponse, type NextRequest } from "next/server";
import { catalogueData } from "@/lib/catalogue";
import { rows } from "@/lib/list";
import { catalogueDoc } from "@/lib/pdf";
import { can, getMe } from "@/lib/session";
import { db } from "@/lib/supabase/server";
export const runtime = "nodejs";

export async function GET(request: NextRequest) {
  const me = await getMe(); if (!me || !can(me, "pricing.view", "pricing.manage")) return new NextResponse("You do not have access to this document.", { status: 403 });
  const q = request.nextUrl.searchParams, want = new Set(q.getAll("product")), keys = new Set(q.getAll("list")), on = /^\d{4}-\d\d-\d\d$/.test(q.get("on") ?? "") ? q.get("on")! : me.today, [data, [biz], supabase] = await Promise.all([catalogueData(), rows("businesses", {}, undefined, true, 1), db()]);
  const lists = data.lists.filter((l) => keys.has(l.key)), chosen = data.products.filter((p) => want.has(p.id) && p.sizes.some((z) => lists.some((l) => z.prices[l.key]))).map((p) => ({ ...p, sizes: p.sizes.filter((z) => lists.some((l) => z.prices[l.key])) }));
  if (!lists.length || !chosen.length) return new NextResponse("Choose at least one product and one kind of price, then try again.", { status: 400 });
  // A picture that is missing or damaged must not stop the price list
  const file = async (path: string | null) => { if (!path) return; const { data: f } = await supabase.storage.from("documents").download(path); if (!f) return; const b = Buffer.from(await f.arrayBuffer()); return b[0] === 0x89 ? { data: b, format: "png" as const } : b[0] === 0xff && b[1] === 0xd8 ? { data: b, format: "jpg" as const } : undefined; };
  const logo = (await file(biz.logo_path)) ?? (await readFile(join(process.cwd(), "assets/logo.png")).then((b) => ({ data: b, format: "png" as const })).catch(() => undefined)), products = await Promise.all(chosen.map(async (p) => ({ name: p.name, sizes: p.sizes, image: await file(p.image_path) }))), doc = { biz, on, lists, note: (q.get("note") ?? "").slice(0, 200) };
  let pdf; try { pdf = await catalogueDoc({ ...doc, logo, products }); } catch (e) { console.error("a picture could not be drawn", e); pdf = await catalogueDoc({ ...doc, products: products.map(({ name, sizes }) => ({ name, sizes })) }); }
  return new NextResponse(new Uint8Array(pdf), { headers: { "Content-Type": "application/pdf", "Cache-Control": "private, no-store", "Content-Disposition": `${q.has("download") ? "attachment" : "inline"}; filename="price-list-${on}.pdf"` } });
}

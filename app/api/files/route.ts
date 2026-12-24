import { NextResponse, type NextRequest } from "next/server";
import { db } from "@/lib/supabase/server";
/** Opens a private file through a one-minute link, if storage policies allow this user to read it. */
export async function GET(request: NextRequest) {
  const path = request.nextUrl.searchParams.get("path") ?? "";
  const { data, error } = await (await db()).storage.from("documents").createSignedUrl(path, 60);
  if (error || !data) return new NextResponse("File not found.", { status: 404 });
  return NextResponse.redirect(data.signedUrl);
}

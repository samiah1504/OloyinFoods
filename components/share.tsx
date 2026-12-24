"use client";
import { Download, MessageCircle, Share2 } from "lucide-react";
import { useState } from "react";
import { toast } from "./toast";

/** Nigerian numbers are usually typed as 080…; WhatsApp needs the country code. */
const wa = (n: string) => { const d = n.replace(/\D/g, ""); return d.startsWith("0") ? "234" + d.slice(1) : d; };
/** Download the PDF, share the file through the phone's own share sheet, or open WhatsApp with a message. */
export function ShareDoc({ url, name, text, phone }: { url: string; name: string; text: string; phone?: string | null }) {
  const [busy, setBusy] = useState(false);
  const share = async () => {
    setBusy(true);
    try {
      const r = await fetch(url); if (!r.ok) throw new Error();
      const file = new File([await r.blob()], name, { type: "application/pdf" });
      if (navigator.canShare?.({ files: [file] })) await navigator.share({ files: [file], text });
      else { const a = document.createElement("a"); a.href = URL.createObjectURL(file); a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 10_000); toast("PDF downloaded. Attach it to your message."); }
    } catch (e) { if ((e as Error).name !== "AbortError") toast("The document could not be prepared. Check your internet and try again.", true); }
    setBusy(false);
  };
  return <><a className="btn btn-plain" href={`${url}?download=1`} download={name}><Download className="size-4" aria-hidden />PDF</a><button type="button" className="btn btn-plain" disabled={busy} onClick={share}><Share2 className="size-4" aria-hidden />{busy ? "Preparing…" : "Share"}</button>{phone && <a className="btn btn-plain" target="_blank" rel="noopener" href={`https://wa.me/${wa(phone)}?text=${encodeURIComponent(text)}`}><MessageCircle className="size-4" aria-hidden />WhatsApp</a>}</>;
}

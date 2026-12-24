"use client";
import { CircleCheck, TriangleAlert } from "lucide-react";
import { useEffect, useState } from "react";

type T = { id: number; text: string; bad?: boolean };
export const toast = (text: string, bad = false) => window.dispatchEvent(new CustomEvent("oloyin-toast", { detail: { text, bad } }));

export function Toaster() {
  const [list, setList] = useState<T[]>([]);
  useEffect(() => {
    const on = (e: Event) => {
      const d = (e as CustomEvent).detail, id = Date.now() + Math.random();
      setList((l) => [...l.slice(-2), { id, ...d }]);
      setTimeout(() => setList((l) => l.filter((x) => x.id !== id)), 5000);
    };
    window.addEventListener("oloyin-toast", on);
    return () => window.removeEventListener("oloyin-toast", on);
  }, []);
  return (
    <div role="status" aria-live="polite" className="pointer-events-none fixed inset-x-4 bottom-24 z-[70] mx-auto flex max-w-sm flex-col gap-2 lg:bottom-6 lg:left-auto lg:right-6">
      {list.map((t) => (
        <div key={t.id} className="flex items-start gap-3 rounded-lg bg-bean-900 px-4 py-3 text-sm text-white shadow-lg">
          {t.bad ? <TriangleAlert className="mt-0.5 size-4 shrink-0 text-honey-400" aria-hidden /> : <CircleCheck className="mt-0.5 size-4 shrink-0 text-honey-400" aria-hidden />}
          <span>{t.text}</span>
        </div>
      ))}
    </div>
  );
}

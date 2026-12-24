import type { Metadata } from "next";
import { OfflineDesk } from "@/components/offline-desk";
import { Toaster } from "@/components/toast";
export const metadata: Metadata = { title: "Offline" };
/** Static on purpose: the service worker keeps this page so it opens with no internet. It holds no business data. */
export default function Page() { return <><OfflineDesk /><Toaster /></>; }

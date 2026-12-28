import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";
import { RegisterSW } from "@/components/pwa";

const pub = localFont({ src: "./fonts/PublicSans.woff2", variable: "--font-public", weight: "100 900", display: "swap" });
const bri = localFont({ src: "./fonts/Bricolage.woff2", variable: "--font-bricolage", weight: "200 800", display: "swap" });

export const metadata: Metadata = {
  title: { default: "Oloyin Foods", template: "%s | Oloyin Foods" },
  description: "Purchases, production, stock, sales and profit for Oloyin Foods in one place.",
  applicationName: "Oloyin Foods",
  appleWebApp: { capable: true, title: "Oloyin Foods", statusBarStyle: "black-translucent" },
  icons: { icon: [{ url: "/icons/icon.svg", type: "image/svg+xml" }, { url: "/icons/icon-192.png", sizes: "192x192" }], apple: "/icons/apple-touch-icon.png" },
  robots: { index: false, follow: false },
};
export const viewport: Viewport = { themeColor: "#0a3d14", width: "device-width", initialScale: 1, viewportFit: "cover" };

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" className={`${pub.variable} ${bri.variable}`} suppressHydrationWarning>
      <body className="min-h-dvh antialiased">{children}<RegisterSW /></body>
    </html>
  );
}

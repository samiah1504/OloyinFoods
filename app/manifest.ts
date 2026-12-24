import type { MetadataRoute } from "next";
export default function manifest(): MetadataRoute.Manifest {
  return {
    id: "/", name: "Oloyin Foods", short_name: "Oloyin", description: "Run the whole food business from one place.",
    start_url: "/", scope: "/", display: "standalone", background_color: "#2f1b11", theme_color: "#2f1b11", orientation: "any", categories: ["business", "productivity"],
    icons: [
      { src: "/icons/icon-192.png", sizes: "192x192", type: "image/png" }, { src: "/icons/icon-512.png", sizes: "512x512", type: "image/png" },
      { src: "/icons/maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
    shortcuts: [{ name: "Record an expense", url: "/expenses/new" }, { name: "Stock", url: "/inventory/raw-materials" }, { name: "Offline entry", url: "/offline" }],
  };
}

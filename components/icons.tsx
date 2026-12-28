import { ArrowLeftRight, BadgeCheck, Banknote, Boxes, ChartColumn, CircleCheckBig, ClipboardList, Factory, FileText, Gauge, History, House, Landmark, Package, ReceiptText, Settings, ShoppingBag, ShoppingCart, Tag, Truck, Users, Wallet, Wheat, Wrench } from "lucide-react";
const MAP = { gauge: Gauge, home: House, check: CircleCheckBig, cart: ShoppingCart, truck: Truck, factory: Factory, wheat: Wheat, box: Boxes, package: Package, swap: ArrowLeftRight, clipboard: ClipboardList, wrench: Wrench, bag: ShoppingBag, receipt: ReceiptText, file: FileText, users: Users, tag: Tag, wallet: Wallet, bank: Landmark, chart: ChartColumn, badge: BadgeCheck, history: History, gear: Settings, cash: Banknote };
export function Icon({ name, className = "size-5" }: { name: string; className?: string }) { const I = MAP[name as keyof typeof MAP] ?? Package; return <I className={className} aria-hidden strokeWidth={1.75} />; }
/** The emblem alone, for small sizes. The full logo carries the name and tagline. */
export function Mark({ className = "size-8" }: { className?: string }) { return <Img src="/icons/icon.svg" alt="" className={className} />; }
export function Logo({ className = "size-40" }: { className?: string }) { return <Img src="/icons/logo.png" alt="Oloyin Foods. Healthy meals, healthy family" className={className} />; }
// Small fixed files that must also load offline
const Img = (p: { src: string; alt: string; className: string }) => <img {...p} alt={p.alt} width={64} height={64} />;

"use client";
import { Bar, BarChart, CartesianGrid, LabelList, Legend, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { money, moneyShort } from "@/lib/format";

/** Validated categorical order (light surface): orange, green, blue, red. */
export const SERIES = ["#e8710a", "#0b6a14", "#4a6fd0", "#b23a48"];
const axis = { fontSize: 12, fill: "#525c54" }, grid = "#e4e8e3";
type Item = Record<string, string | number>;

function Tip({ active, payload, label }: { active?: boolean; payload?: { name: string; value: number; color: string }[]; label?: string }) {
  if (!active || !payload?.length) return null;
  return <div className="rounded-md border bg-white px-3 py-2 text-sm shadow-md"><div className="mb-1 font-semibold">{label}</div>{payload.map((p) => <div key={p.name} className="flex items-center gap-2"><span className="size-2.5 rounded-sm" style={{ background: p.color }} /><span className="text-ink-2">{p.name}</span><span className="num ml-auto pl-4 font-medium">{money(p.value)}</span></div>)}</div>;
}
const Table = ({ data, x, series }: { data: Item[]; x: string; series: { key: string; name: string }[] }) => <details className="mt-3 text-sm"><summary className="text-ink-2">Show as table</summary><div className="overflow-x-auto"><table className="num mt-2 w-full"><thead><tr className="text-left text-ink-2"><th className="py-1 font-medium">Month</th>{series.map((s) => <th key={s.key} className="py-1 pl-3 text-right font-medium">{s.name}</th>)}</tr></thead><tbody>{data.map((d) => <tr key={String(d[x])} className="border-t"><td className="py-1">{d[x]}</td>{series.map((s) => <td key={s.key} className="py-1 pl-3 text-right whitespace-nowrap">{money(d[s.key])}</td>)}</tr>)}</tbody></table></div></details>;
const legend = { wrapperStyle: { fontSize: 13, paddingBottom: 8 }, verticalAlign: "top" as const, align: "left" as const, iconSize: 10, itemSorter: null, formatter: (v: string) => <span className="text-ink-2">{v}</span> };

export function MonthBars({ data, series, height = 250 }: { data: Item[]; series: { key: string; name: string }[]; height?: number }) {
  return <figure><div style={{ height }}><ResponsiveContainer width="100%" height="100%"><BarChart data={data} barGap={2} barCategoryGap="28%" margin={{ left: 0, right: 4, top: 4, bottom: 0 }}><CartesianGrid vertical={false} stroke={grid} /><XAxis dataKey="label" tick={axis} tickLine={false} axisLine={{ stroke: "#c3cbc3" }} /><YAxis tick={axis} tickLine={false} axisLine={false} width={56} tickFormatter={moneyShort} /><Tooltip content={<Tip />} cursor={{ fill: "#00000008" }} isAnimationActive={false} />{series.length > 1 && <Legend {...legend} />}{series.map((s, i) => <Bar key={s.key} dataKey={s.key} name={s.name} fill={SERIES[i]} maxBarSize={24} radius={[4, 4, 0, 0]} isAnimationActive={false} />)}</BarChart></ResponsiveContainer></div><Table data={data} x="label" series={series} /></figure>;
}
export function MonthLine({ data, series, height = 220 }: { data: Item[]; series: { key: string; name: string }[]; height?: number }) {
  return <figure><div style={{ height }}><ResponsiveContainer width="100%" height="100%"><LineChart data={data} margin={{ left: 0, right: 12, top: 8, bottom: 0 }}><CartesianGrid vertical={false} stroke={grid} /><XAxis dataKey="label" tick={axis} tickLine={false} axisLine={{ stroke: "#c3cbc3" }} /><YAxis tick={axis} tickLine={false} axisLine={false} width={56} tickFormatter={moneyShort} /><Tooltip content={<Tip />} cursor={{ stroke: "#7f8a81" }} isAnimationActive={false} />{series.length > 1 && <Legend {...legend} />}{series.map((s, i) => <Line key={s.key} dataKey={s.key} name={s.name} stroke={SERIES[i]} strokeWidth={2} dot={{ r: 4, fill: SERIES[i], stroke: "#fff", strokeWidth: 2 }} activeDot={{ r: 5 }} isAnimationActive={false} />)}</LineChart></ResponsiveContainer></div><Table data={data} x="label" series={series} /></figure>;
}
/** Ranked amounts. One measure, one colour. */
export function RankBars({ data, height }: { data: { name: string; value: number }[]; height?: number }) {
  const d = data.slice(0, 8);
  return <div style={{ height: height ?? d.length * 38 + 10 }}><ResponsiveContainer width="100%" height="100%"><BarChart data={d} layout="vertical" margin={{ left: 0, right: 64, top: 0, bottom: 0 }}><XAxis type="number" hide domain={[0, "dataMax"]} /><YAxis type="category" dataKey="name" tick={{ ...axis, fontSize: 13, fill: "#17201a" }} width={130} tickLine={false} axisLine={false} /><Tooltip content={<Tip />} cursor={{ fill: "#00000008" }} isAnimationActive={false} /><Bar dataKey="value" name="Amount" fill={SERIES[0]} maxBarSize={18} radius={[0, 4, 4, 0]} isAnimationActive={false}><LabelList dataKey="value" position="right" formatter={(v) => moneyShort(Number(v))} style={{ fontSize: 12, fill: "#525c54" }} /></Bar></BarChart></ResponsiveContainer></div>;
}

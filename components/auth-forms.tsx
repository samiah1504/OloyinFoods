"use client";
import Link from "next/link";
import { useState, type FormEvent, type ReactNode } from "react";
import { browserDb } from "@/lib/supabase/client";
import { ErrorText, Field, Submit } from "./forms";

function useForm(go: (v: Record<string, string>) => Promise<string | void>) {
  const [busy, setBusy] = useState(false), [error, setError] = useState("");
  return { busy, error, submit: async (e: FormEvent<HTMLFormElement>) => { e.preventDefault(); setBusy(true); setError(""); const msg = await go(Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>).catch(() => "No internet connection. Please try again."); if (msg) { setError(msg); setBusy(false); } } };
}
const Title = ({ children, sub }: { children: ReactNode; sub?: string }) => <div className="mb-5"><h1 className="text-2xl font-bold">{children}</h1>{sub && <p className="mt-1 text-sm text-ink-2">{sub}</p>}</div>;
const Input = ({ name, label, type = "text", auto, hint, min }: { name: string; label: string; type?: string; auto?: string; hint?: string; min?: number }) => <Field label={label} required hint={hint}>{(id) => <input id={id} name={name} type={type} autoComplete={auto} required minLength={min} className="input" />}</Field>;

export function LoginForm({ next, notice }: { next?: string; notice?: string }) {
  const f = useForm(async (v) => {
    const { error } = await browserDb().auth.signInWithPassword({ email: v.email.trim(), password: v.password });
    if (error) return /invalid/i.test(error.message) ? "That email and password do not match." : /banned/i.test(error.message) ? "This account has been deactivated. Contact the business owner." : /fetch/i.test(error.message) ? "No internet connection. Please try again." : error.message;
    location.href = next && /^\/(?![/\\])/.test(next) ? next : "/";
  });
  return <form method="post" onSubmit={f.submit} className="space-y-4"><Title>Sign in</Title>{notice && <p className="rounded-md bg-good-bg px-3 py-2.5 text-sm text-good">{notice}</p>}<Input name="email" label="Email" type="email" auto="username" /><Input name="password" label="Password" type="password" auto="current-password" /><ErrorText>{f.error}</ErrorText><Submit busy={f.busy} className="btn-primary w-full">Sign in</Submit><Link href="/forgot-password" className="link block text-center text-sm">Forgot your password?</Link></form>;
}
export function ForgotForm() {
  const [sent, setSent] = useState(false);
  const f = useForm(async (v) => { const { error } = await browserDb().auth.resetPasswordForEmail(v.email.trim(), { redirectTo: `${location.origin}/auth/confirm` }); if (error && !/not found/i.test(error.message)) return error.message; setSent(true); });
  if (sent) return <><Title sub="If that email has an account, a link to set a new password is on its way. If you do not use email, ask the owner to set a new password for you.">Check your email</Title><Link href="/login" className="btn btn-plain w-full">Back to sign in</Link></>;
  return <form method="post" onSubmit={f.submit} className="space-y-4"><Title sub="We will email you a link to set a new one.">Reset your password</Title><Input name="email" label="Email" type="email" auto="username" /><ErrorText>{f.error}</ErrorText><Submit busy={f.busy} className="btn-primary w-full">Send link</Submit><Link href="/login" className="link block text-center text-sm">Back to sign in</Link></form>;
}
export function NewPasswordForm() {
  const f = useForm(async (v) => { if (v.password !== v.again) return "The two passwords are different."; const { error } = await browserDb().auth.updateUser({ password: v.password }); if (error) return /session/i.test(error.message) ? "This link has expired. Request a new one." : error.message; location.href = "/"; });
  return <form method="post" onSubmit={f.submit} className="space-y-4"><Title>Set a new password</Title><Input name="password" label="New password" type="password" auto="new-password" min={8} hint="At least 8 characters." /><Input name="again" label="Type it again" type="password" auto="new-password" min={8} /><ErrorText>{f.error}</ErrorText><Submit busy={f.busy} className="btn-primary w-full">Save password</Submit></form>;
}
export function SetupForm() {
  const f = useForm(async (v) => {
    const r = await fetch("/api/setup", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(v) }), d = await r.json();
    if (!d.ok) return d.error;
    await browserDb().auth.signInWithPassword({ email: v.email.trim(), password: v.password }); location.href = "/";
  });
  return <form method="post" onSubmit={f.submit} className="space-y-4"><Title sub="This creates the business and the owner account. It can only be done once.">Set up your business</Title><Input name="business" label="Business name" /><Input name="full_name" label="Your full name" auto="name" /><Input name="email" label="Your email" type="email" auto="username" /><Input name="password" label="Password" type="password" auto="new-password" min={8} hint="At least 8 characters." /><Input name="token" label="Setup code" hint="The SETUP_TOKEN value from your hosting settings." /><ErrorText>{f.error}</ErrorText><Submit busy={f.busy} className="btn-primary w-full">Create business</Submit></form>;
}
export function SignOutButton() { return <button className="btn btn-primary w-full" onClick={async () => { await browserDb().auth.signOut(); location.href = "/login"; }}>Sign out</button>; }

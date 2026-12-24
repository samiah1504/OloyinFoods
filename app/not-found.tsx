import Link from "next/link";
export default function NotFound() { return <div className="card mx-auto mt-12 max-w-md p-8 text-center"><h1 className="text-lg font-bold">Record not found</h1><p className="mt-2 text-sm text-ink-2">It may have been typed wrongly, or you may not have access to it.</p><Link href="/" className="btn btn-primary mt-5">Go to the start page</Link></div>; }

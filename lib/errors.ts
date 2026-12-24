/** Turns database errors into something a storekeeper can act on. Our own messages (P0001 etc.) pass through. */
export function friendly(e: { code?: string; message: string }): { error: string; code?: string } {
  if (e.code === "P0409") return { error: e.message, code: "duplicate" };
  if (e.code === "42501") return { error: /permission denied/.test(e.message) ? "You do not have permission to do this." : e.message, code: "forbidden" };
  if (e.code === "P0001") return { error: e.message };
  if (e.code === "40P01" || e.code === "55P03" || e.code === "40001") return { error: "Someone else was updating the same record. Please try again.", code: "retry" };
  if (e.code === "23505") return { error: "This record already exists." };
  if (e.code === "23514" || e.code === "22P02" || e.code === "22007" || e.code === "22008" || e.code === "22003") return { error: "One of the values entered is not allowed. Please check the form." };
  console.error("database error", e.code, e.message);
  return { error: "Something went wrong and nothing was saved. Please try again." };
}

// Rows come from typed SQL views; pages read only the columns they display.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type Row = Record<string, any>;
export type Option = { value: string; label: string; hint?: string };
export type Me = {
  id: string; full_name: string; email: string; role: string; role_key: string; is_owner: boolean;
  permissions: string[]; business: Row; today: string; unread: number;
};
export type SearchParams = Promise<Record<string, string | string[] | undefined>>;

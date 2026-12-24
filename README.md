# Oloyin Foods

Business management for a food processing company: buying, stock, production, packaging, equipment, costing, sales, invoices, expenses, staff and accounts in one installable web app.

Next.js 16, React 19, TypeScript, Tailwind CSS, Supabase (Postgres, Auth, Storage), deployed on Vercel.

| Read this | For |
|---|---|
| [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) | Putting it online with Supabase and Vercel |
| [docs/ADMIN_GUIDE.md](docs/ADMIN_GUIDE.md) | First-day set-up and daily use, for the owner |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How stock, costs, accounts and permissions work |
| [docs/TESTING.md](docs/TESTING.md) | What was tested, results and known limits |

## Run it on your computer

Needs Node 22+ and Docker.

```bash
npm install
npx supabase start                 # prints the local URL and keys
cp .env.example .env.local         # fill in the values it printed, and choose a SETUP_TOKEN and CRON_SECRET
npm run dev                        # http://localhost:3000 opens the set-up page
```

### Demo data (development only)

```bash
npx supabase db reset              # wipes the LOCAL database
npm run seed:demo
```

This plays four months of made-up trading through the same database functions the app uses, then prints the logins. The script stops if the database already holds a business, and refuses any database that is not on this computer unless you add `--allow-remote` for a separate demo project. The app itself contains no sample data.

## Checks

```bash
npm run check        # types, lint, unit and database tests (needs local Supabase)
npm run build && npm run test:e2e
```

## Layout

```
app/(app)/      one folder per module      app/api/     writes, files, PDF and Excel, daily job
components/     forms, tables, charts      lib/         sessions, validation, reports, offline queue
supabase/migrations/   tables, business rules, permissions
scripts/        demo data                  tests/       unit, db, e2e
```

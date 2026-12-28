# Deployment

You need a Supabase account, a Vercel account and this repository on GitHub. Allow about an hour the first time.

## 1. Database (Supabase)

1. Create a project. Pick the region closest to Nigeria that is offered (usually London or Frankfurt) and keep the database password safe.
2. **Without a computer set up for coding:** open [`supabase/all-in-one.sql`](../supabase/all-in-one.sql), copy all of it, paste it into Supabase > SQL Editor and press Run once. It ends with "Oloyin Foods database is ready". Then go to step 3.

   **Or with the command line,** in this repository:
   ```bash
   npx supabase login
   npx supabase link --project-ref YOUR-PROJECT-REF
   npx supabase db push
   ```
   This creates every table, rule and the private file store. Do **not** run `supabase config push`: `supabase/config.jsonc` holds settings for local development.
3. In the Supabase dashboard, under **Authentication**:
   - Turn **off** "Allow new users to sign up". Staff logins are created inside the app.
   - Set the minimum password length to 8.
   - Under URL configuration, set the Site URL to your app's address and add `https://YOUR-ADDRESS/**` to the redirect URLs.
   - Set up **custom SMTP** with an email provider. Without it, Supabase's built-in email is limited to a handful of messages, so "Forgot your password?" will be unreliable. The owner can still set staff passwords in the app.
4. Under Project settings > API, copy the project URL, the publishable key and the secret key.

## 2. App (Vercel)

1. Import the GitHub repository. Vercel detects Next.js; leave the build settings alone.
2. Add these environment variables for **Production** (see `.env.example`):

   | Name | Value |
   |---|---|
   | `NEXT_PUBLIC_SUPABASE_URL` | Project URL |
   | `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | Publishable key |
   | `SUPABASE_SECRET_KEY` | Secret key. Mark it sensitive. Never give it a `NEXT_PUBLIC_` name |
   | `SETUP_TOKEN` | A long random value (`openssl rand -hex 24`) |
   | `CRON_SECRET` | Another long random value |

3. Deploy, then add your domain. In `vercel.json`, a job runs once a day at 05:10 UTC (06:10 in Lagos): overdue invoices, maintenance reminders, expiry warnings, depreciation and the monthly report. Vercel sends `CRON_SECRET` by itself.
4. Preview deployments: give them a **different** Supabase project, or do not set the variables for Preview. Otherwise previews write to your real books.

## 3. First sign-in

Open `https://YOUR-ADDRESS/setup`, enter the business name, your details and the `SETUP_TOKEN`. The page works once and then closes itself. You can delete `SETUP_TOKEN` afterwards. Continue with [ADMIN_GUIDE.md](ADMIN_GUIDE.md).

Check these before inviting staff:

- [ ] Sign out, sign in, and reset your password by email
- [ ] Upload a logo and open an invoice PDF
- [ ] Install the app on a phone (Chrome: Install app; iPhone Safari: Share > Add to Home Screen)
- [ ] In Vercel > Cron Jobs, run the daily job once and see status 200

## Updates

Changes to the database are new files in `supabase/migrations` (`npx supabase migration new name`). Never edit a migration that has already been pushed. Run `npx supabase db push` first, then deploy the app.

## Backups

- Supabase paid plans take daily backups; point-in-time recovery is an add-on. The free plan has no automatic backups and pauses unused projects, so do not run the business on it.
- Keep your own weekly copy as well: `npx supabase db dump --data-only -f backup.sql`. Uploaded receipts are in Storage, not in that file; copy the `documents` bucket separately.
- Practise restoring into a spare project once before you rely on it.

## If something goes wrong

| What you see | Cause |
|---|---|
| "Set the SETUP_TOKEN environment variable first" | Add the variable and redeploy |
| The set-up page sends you to sign in | The business already exists |
| Reset email link goes to the wrong address | Site URL or redirect URLs in Supabase |
| Daily job shows 401 | `CRON_SECRET` is missing, or was changed without redeploying |
| "That email already has a login" for a new person | An earlier attempt was cut off. Check the staff list; if they are not there, delete that user in Supabase > Authentication and add them again |

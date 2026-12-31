# Daily Dinosaur Fossil Hunt

An online, multi-player daily dinosaur-location quiz. Built with a static HTML frontend, Supabase Auth/Postgres RPCs, Leaflet maps and Vercel hosting.

## Included
- Email/password player accounts.
- One attempt per authenticated player per UTC date, enforced by a database unique constraint.
- Seven editable questions per date.
- Protected operator dashboard.
- Coordinates and scoring are handled server-side; players never receive answer coordinates before submitting.
- Daily leaderboard.
- Automatic challenge rollover at 00:00 UTC (the date is calculated by Postgres in UTC).
- Retro arcade styling and the original seven starter dinosaurs.

## 1. Create Supabase project
Create a project at https://supabase.com and open **SQL Editor**.
Run the full contents of `supabase/schema.sql`.

## 2. Configure the website
Open `index.html` and replace:
- `YOUR_SUPABASE_PROJECT_URL`
- `YOUR_SUPABASE_ANON_KEY`

Find both in Supabase: **Project Settings → API**.
The anon/publishable key is intended for browser use. Never put a `service_role` key in this file.

## 3. Create your operator account
1. Open the website locally or after deploying it.
2. Create an account with the email you want to use as operator.
3. In Supabase, open **Authentication → Users** and copy that account's UUID.
4. In SQL Editor, run (replace the UUID):
   ```sql
   insert into public.admin_users(user_id)
   values ('PASTE-YOUR-AUTH-USER-UUID-HERE')
   on conflict do nothing;
   ```
5. Sign out and sign back in. The operator dashboard should now appear.

Only UUIDs explicitly inserted into `admin_users` can publish/edit challenges. Do not expose this table or add an admin signup button.

## 4. Publish the first challenge
The dashboard loads seven example dinosaurs. Edit the JSON and click **SAVE / PUBLISH CHALLENGE**.
Set the date to today's UTC date to publish today's challenge, or tomorrow's UTC date to prepare it in advance. The challenge automatically becomes active at 00:00 UTC on its date.

Each question object needs:
- `dinosaur`: name shown to players
- `clue`: optional clue shown to players
- `formation`: answer revealed after submission
- `region`: answer region revealed after submission
- `lat`, `lng`: representative target coordinates

Use seven objects exactly. Coordinates should be representative reference points for the fossil locality, not misleadingly presented as exact specimen findspots.

## 5. Deploy to Vercel
1. Create a GitHub repository and upload `index.html` and the `supabase` folder.
2. Import the repository at https://vercel.com.
3. Choose the default static-site settings (no build command; output directory `.`).
4. Deploy. Add your custom domain in Vercel if desired.

You can also test `index.html` locally, but hosted deployment is needed for a shared online game.

## Important operational notes
- UTC reset is based on the Supabase database clock, not the visitor's device clock or Irish local time.
- Accounts are required so the database can enforce one attempt per person per day.
- The leaderboard is for the current UTC day and displays the top 50 attempts in the database (the page shows the top 10).
- The current starter dinosaur coordinates are illustrative regional reference points. Review/edit them before publishing.
- A user can create multiple accounts unless you add an identity-verification or invite-only policy. One attempt per account is enforced; it is not a guarantee of one attempt per human.
- For a real public launch, configure Supabase email confirmation, password reset, rate limits/CAPTCHA, backups and your privacy notice.
- The app uses third-party CDNs for Leaflet, Supabase JS and fonts, and OpenStreetMap tiles.

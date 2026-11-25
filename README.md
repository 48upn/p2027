# Packaging2027

Mobile-first Next.js + TypeScript inventory app, independent from Gift2027.

## Run
npm install
Copy .env.example to .env.local and set the Supabase publishable key.
npm run dev

## Database
The production project already contains the schema. Do not run schema.sql again there.
For a fresh project, run supabase/schema.sql in SQL Editor.
Create a user in Authentication > Users and grant membership using SQL:
insert into public.members(user_id,role) values ('USER_UUID','admin');

Only verified opening stock and logo variants should be entered. Seven parent codes were imported from the VINAPHAT FM DATA sheet. No automated Sheets sync or unverified opening stock is included.

## Deployment
Import this private repository into the existing Vercel packaging2027 project, set public environment variables and build. PWA is online-only. JSON export is available; restore/reset and end-to-end tests are not implemented. 

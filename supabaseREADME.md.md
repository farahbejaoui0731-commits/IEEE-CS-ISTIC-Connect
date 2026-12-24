# Supabase backend: IEEE CS ISTIC Connect

## What it is and why
Database, login, access rules and file storage for the app. No UI.

| Part | What it does |
| --- | --- |
| 13 tables | users, private membership numbers, admins, events, registrations, attendance, coin rules and history, submissions, badges, referrals, notifications |
| Coin history | rows can't be edited or deleted; fix mistakes with a new row |
| Login | email and password; profile created automatically; admins verify IEEE members |
| Access rules | students see their own private data; they can't change role, membership, coins or XP |
| Storage | posters, profile pictures and proof files, all private |

## Files
- `schema.sql`: all the SQL. Already run on our project, so don't run it there again.
- `part3_test.sql`, `part4_test.sql`: access tests. They need the users `ali@`, `sara@` and `admin@example.com`.

## How the UI connects
Use `@supabase/supabase-js` and `@supabase/ssr`. Put the project URL and the **publishable** key in `.env.local` and don't commit it. Never use the secret key in the browser.

| Task | Use |
| --- | --- |
| Sign up | `signUp` with `full_name`, `birth_date` (YYYY-MM-DD), `study` |
| Log in, reset password | `signInWithPassword`, `resetPasswordForEmail`, `updateUser` |
| Add membership number | insert into `membership_numbers` (`user_id`, `membership_number`) |
| Register | insert into `registrations` (`user_id`, `event_id`) |
| Referral | insert into `referrals` (`referred_id`, `referrer_name`) |
| Rankings | read `rankings`; split by `is_member`; sort by `monthly_coins` |
| Admin verifies a member | update `verified_at`, `verified_by` |
| Poster | `event-posters/EVENT_ID` |
| Profile picture | `avatars/APP_ID/avatar` (`upsert`) |
| Proof file | upload `proofs/USER_ID/EVENT_ID/1` or `2`, then insert into `submissions` with that path as `file_path` |
| Show a file | `createSignedUrl`, short lifetime |

## Likely questions
- **Does registering give coins?** No.
- **Who builds the QR check and coin awards?** Not decided. Admins can add attendance and coin rows.
- **"Permission denied" or empty result?** Check login and rules. Don't turn RLS off.
- **Server functions can't read a table?** Add the needed `grant` for `service_role`.
- **Are badges automatic?** Not yet.
- **Can students cancel a registration or replace a proof?** No.
- **How to add an admin?** In the dashboard, `admins` table.

## Still to do
- [ ] Review the pull request
- [ ] Confirm all 11 storage checks show PASS
- [ ] Set up an email service (SMTP)
- [ ] Remove test accounts and data before launch
- [ ] Check the separate histories of `main` and `dev`

# Study Mate v2: accounts, admin dashboard, points, reminders

Students sign up, verify their email, earn points, and get reminders. You manage everything from the Admin tab inside the site. The Anthropic key stays on the server.

IMPORTANT: this code was tested with simulated services only (a local Postgres, a fake browser login, and mock email/WhatsApp). It has NOT been run against a real Supabase, Anthropic, Resend or WhatsApp account. Expect to fix one or two small things on the first real run, and test with 2 friends before sharing.

## What you need
1. Supabase account (free plan is enough to start).
2. Anthropic API account with a payment method (pay-as-you-go).
3. Netlify Drop (app.netlify.com/drop) to host the `site` folder.
4. Optional, for email reminders: a Resend account (resend.com) with a verified sending domain.
5. Optional, for WhatsApp reminders: a Meta WhatsApp Business (Cloud API) account with an approved message template.

## Set up
1. **Create the project** in Supabase. Save the database password.
2. **Create the tables.** SQL Editor, New query, paste all of `supabase/schema.sql`, Run. It is safe to run again later.
3. **Add your keys to the site.** Project Settings, API: copy the Project URL and the publishable key into `site/config.js`. Never put a secret key there.
4. **Deploy the functions** (Edge Functions, Deploy a new function, Via Editor). Turn "Verify JWT" OFF for both:
   - `sm-ai` from `supabase/functions/sm-ai/index.ts`
   - `sm-remind` from `supabase/functions/sm-remind/index.ts`
   - `sm-pay` from `supabase/functions/sm-pay/index.ts` (Premium payments)
5. **Add secrets** (Edge Functions, Secrets):
   - AI: either `GEMINI_API_KEY` (free key from aistudio.google.com, plus optional `GEMINI_MODEL`) or `ANTHROPIC_API_KEY` (console.anthropic.com, optional `MODEL`). If both are set, Gemini is used.
   - `SM_SERVICE_KEY` (your Supabase secret key)
   - `CRON_KEY` (make up a long random password; used by the daily timer)
   - optional `MODEL`
   - for email: `RESEND_API_KEY`, `FROM_EMAIL` (for example `Study Mate <hello@yourdomain.com>`)
   - for WhatsApp: `WA_PHONE_ID`, `WA_TOKEN`
   - for Premium payments (optional, skip until you have Paystack): `PAYSTACK_SECRET` and `SITE_URL`
   A channel whose secrets are missing is skipped.
6. **Email verification with a CODE (not a link).** Authentication, Providers, Email: turn "Confirm email" ON. Then open Authentication, Email Templates (also called Emails, Templates) and change two templates so they show the code:
   - **Confirm signup**: set the message body to
     `<h2>Your Study Mate code</h2><p>Your verification code is: <b>{{ .Token }}</b></p><p>It expires soon. If you did not sign up, ignore this email.</p>`
   - **Reset password**: set the message body to
     `<h2>Reset your Study Mate password</h2><p>Your code is: <b>{{ .Token }}</b></p>`
   Do not use `{{ .ConfirmationURL }}`, because that makes a link. Under Authentication, Providers, Email you can also set the code length (6 is fine; the site accepts 6 to 10 digits).
   Also add your own email sender: Authentication, SMTP Settings (Resend works), because Supabase's built-in sender allows only a few emails an hour.
7. **Tell Supabase your web address.** Authentication, URL Configuration: put your Netlify address in Site URL.
8. **Publish the site.** Drag the `site` folder to Netlify Drop.
9. **Create your admin login (no sign-up needed).** In Supabase: Authentication, Users, Add user, Create new user. Type your email and a password and tick "Auto Confirm User". Then in SQL Editor run:
   `update public.profiles set is_admin = true where email = 'you@example.com';`
   Open your site and log in with that email and password. An **Admin** tab appears next to Profile. Students never see it, and the database refuses admin actions from anyone else.
10. **Fill in Site settings** in the admin page: your WhatsApp channel link (shown after sign-up), social accounts, welcome messages, privacy and terms links.

## What the student sees
- Sign up: full name, age, school (still in school or graduated), level (optional), WhatsApp number, email, password and confirm password. Under 18s must tick a parent/guardian box. Reminder and chat-saving boxes are optional and unticked.
- After "Sign up": a pop-up with your WhatsApp channel link. They tap Follow, come back, tap continue, then see "Verify your email". They cannot log in until the email is verified. (The site cannot check whether they really followed. It only asks them to come back.)
- New students see "Hi, I am your Study Mate. Feel free to ask me any question." Returning students see your welcome-back message with their points and streak. Both texts are editable.
- Points show at the top and on the Profile tab, with a rank (Starter to Master) and recent history. The Profile tab also has "Complete your profile", About, education, goals, contact, reminder choices and privacy.
- A bell shows messages you send from the admin page.

## Points
Points are added by the database, using the amounts you set in Site settings, with a daily cap per student. The browser only reports what happened (answer, quiz, card, chat, study day). A determined student could fake those reports, so do not give real prizes for points without extra checks.

## Reminders
Students are reminded only if they ticked the box for that channel (in-app, email, WhatsApp), were not seen recently, and have not studied today. At most one reminder a day each.
- Try it: admin page, Messages and reminders, "Dry run" (counts only), then "Send reminders now".
- Automatic daily run: in SQL Editor (replace the two values), this sends at 17:00 Lagos time:
```
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('study-mate-reminders', '0 16 * * *', $$
  select net.http_post(
    url := 'https://YOUR-PROJECT.supabase.co/functions/v1/sm-remind',
    headers := jsonb_build_object('Content-Type','application/json','x-cron-key','YOUR_CRON_KEY'),
    body := '{"mode":"run"}'::jsonb);
$$);
```
- Email: needs a verified domain in Resend. Without it, sends fail or go to spam.
- WhatsApp: messages to people who have not messaged you first must use a template approved by Meta (name and language go in Site settings, Reminder wording), and Meta charges per message. Only students who ticked the WhatsApp box are messaged.

## AI provider: Gemini free key
- Gemini works through `sm-ai`. Set `GEMINI_API_KEY`. If replies fail, open Google AI Studio and copy a current free model name into the `GEMINI_MODEL` secret.
- The free Gemini quota is per project, not per student, and is small (reported as roughly 500 requests a day for the cheapest Flash-Lite model and about 20 a day for bigger ones). 20 free replies per student a day will run past that after a few dozen active students. Watch for "rate_limited" in the function Logs, and lower the free daily limit in Site settings if needed.
- On Google's free tier, prompts and answers may be used by Google to improve its products. Your students' questions and uploaded notes go to Google. Tell students in your privacy notice, or use a paid Gemini key.

## Free and Premium
- Paid Premium is OFF until you tick "Turn on paid Premium" in Site settings, Premium plan. Until then everyone has the free daily limit, and you can still give Premium by hand (Users, Make premium). Do not turn it on until `sm-pay` and your Paystack key are set up.
- Free students get 20 AI replies a day (Site settings, Daily AI limits). After that the site offers Premium (unlimited replies).
- Price and days per payment: Site settings, Premium plan. Default 2,000 naira for 30 days.
- Paying: Paystack's own checkout page, then back to your site. `sm-pay` asks Paystack if the payment succeeded, checks amount and student, then turns Premium on. Each payment reference works once.
- You can also set Premium by hand in the admin page, Users.
- "Unlimited" still has a hidden safety cap (Site settings, Premium safety cap, default 1000) to protect your Anthropic bill. If an older setting says 300, raise it.
- Not included: Paystack webhook, receipts, automatic renewal. Test with a Paystack TEST key first.

## Paid Final Year Project (version 7)
The Project tab can be sold on its own. It is off by default, so nothing changes until you turn it on.
1. Run `study-mate-v7.sql` once in the Supabase SQL Editor.
2. Redeploy both Edge Functions with the files in this folder: the AI function (`smooth-action`, from `sm-ai-function.ts`) and the payment function (`sm-pay`, from `sm-pay-function.ts`).
3. In Admin > Site settings > Final Year Project (paid): set the price (default 5,000 naira), the days of access (default 365), then turn on "Charge for the Final Year Project" and save.
4. Students who have not paid see a payment card in the Project tab. After Paystack confirms the payment, the Project tab opens.
5. The server checks the payment and the access, not the browser. Admins always have access. To give access by hand (for example after a bank transfer), open Admin > Users and tap "Project access".

## Private admin door
There is no "Admin sign in" link on the public pages. Admins open the site address followed by `#admin`, for example `https://your-site/#admin`. This only hides the door. Anyone who knows the address can open the login page, but only accounts marked as admin get past the waitlist or maintenance page, and the database refuses admin actions from everyone else.

## Using chats to improve Study Mate
You cannot train Claude itself. Instead, read thumbs-down feedback and saved chats (only from students who agreed) in the admin page, then add guidance under Site settings, AI teaching style. It is added to every chat. For bigger changes edit `var RULES` in `site/app.js`.

## Privacy and the law
You hold names, ages, phone numbers, emails and, with permission, chats. Nigeria's NDPA 2023 applies. Publish a privacy notice and terms (link them in Site settings), get a lawyer to check them, collect only what you need, and give students a way to contact you. Deleting a user in Supabase (Authentication, Users) deletes their data.

## Folder contents
- `site/index.html`: the whole site in ONE file (app, login, points, profile and the Admin tab). Put your Supabase URL and key at the top of its script section.
- `supabase/schema.sql`
- `supabase/functions/sm-ai/index.ts`, `supabase/functions/sm-remind/index.ts`, `supabase/functions/sm-pay/index.ts`

Real issue:   **_Letting PATCH /api/profile change phone without re-verification is a security hole**

Phone number is your auth identifier — it's what /api/auth/send-otp and /api/auth/verify-otp use to prove who someone is. If PATCH /api/profile lets a logged-in user silently overwrite their phone field with any string, you've created a way to change the credential that logs you in without proving you control the new number. Concretely: someone borrows/steals a session token, or a bug/bad actor calls this endpoint directly, and now future logins for that account go through a phone number the real account owner never verified.

Compare to how you already treat email/phone at signup — that flow makes you prove ownership via OTP before it's usable as a login credential. A silent PATCH to phone skips that proof entirely.

Fix: don't let PATCH /api/profile touch phone as a plain field update. If you want "change my phone number" as a feature, it should be its own flow: user enters new number → you send an OTP to that number → they verify it → then the backend updates users.phone. Same reasoning applies to email if you ever use email for login/password reset, though it's lower stakes here since email doesn't appear to be an auth path currently.

Tell your dev: drop phone (and probably email) from the generic PATCH /api/profile for now. If profile editing needs to exist at all in v1, scope it to fields that don't double as auth credentials — which, per his own table, is currently... nothing, since the users table only has id, email, phone, hashed_password. That's worth sitting with: there may be no safe field to make editable here yet, until you add non-auth profile fields (display name, avatar, etc.) to the schema.


**_One important gap to flag to your dev: these Supabase RLS policies key off auth.uid()**

One important gap to flag to your dev: these Supabase RLS policies key off auth.uid() — Supabase's own auth session. But you've moved auth off Supabase's session system and onto your own Phoenix Bearer tokens. If the iOS app is uploading directly via the Supabase client SDK, it needs its own valid Supabase auth session (separate from your Phoenix session_token) for auth.uid() to resolve and these policies to work. Worth confirming with your dev: is the iOS app still maintaining a live Supabase client session alongside the Phoenix token, or did that get removed when you cut Supabase out of the auth flow? If it was removed, auth.uid() will be null and every upload will fail the policy check — you'd need to either restore a lightweight Supabase session solely for Storage auth, or move the upload through your own backend after all (defeating the "iOS uploads directly" goal you just chose).

That last point is worth resolving before he builds the iOS upload code — it's the kind of thing that looks fine until the first real upload attempt 403s.


**_so when i hit save it does save the phone but it doesnt show it right awaylike it does for other fields. but on refresh of page it shows the phone ,**



# StayServe — Deployment & Configuration Guide

This document covers what has to be deployed and configured for the repaired
app to work end to end: the Firebase Cloud Functions (including the new OTP
functions), the Firestore rules, and the environment variables that drive OTP
delivery.

---

## 1. Prerequisites

| Tool | Version | Notes |
|------|---------|-------|
| Flutter | 3.50.0 (Dart 3.14.0) | `flutter --version` |
| Node.js | 22 | Required by `functions/` (`"runtime": "nodejs22"` in `firebase.json`) |
| Firebase CLI | 15.36.0 | Root `npm ci` installs the pinned local copy |

Firebase project: **`myfirstapp-fa30f52b`**
Android app id: `1:96035616668:android:cfc3cf3dab21aa9488fa59`

The commands below are shown as `firebase`. If Firebase CLI is installed only by
the root `npm ci`, run them as `npx firebase ...` from the repository root.

---

## 2. Firebase configuration lives in the repo

`lib/firebase/firebase_config.dart` contains separate Android, iOS and Web
Firebase options.

The project has separate Android, iOS and Web Firebase apps. The Web app is
`1:96035616668:web:21b41ac4b3224e4d88fa59`; its options are selected by
`kIsWeb` in `lib/firebase/firebase_config.dart`. Browser App Check remains
disabled until a reCAPTCHA v3 site key is configured, but authentication and
the normal Firebase services are ready for the published Hosting site.

### 2.1 The web app is served by Firebase Hosting

The published web app lives on **Firebase Hosting**:

| What | Value |
|---|---|
| the site | `https://myfirstapp-fa30f52b.web.app` |
| the folder which is uploaded | `build/web` — the output of `flutter build web` |
| the rewrite | every unknown path goes to `/index.html` (the single page application) |
| the functions | `functions/` — the same backend which the app uses |
| the custom domain | `stayserve.co.in` and `www.stayserve.co.in` |

The custom domain is attached to **Hosting** and **not** to App Hosting (see
below). Its DNS records are still missing — the owner has to add them at the
registrar, see section 9.

#### The legacy App Hosting backends were deleted

The project does not use Cloud App Hosting. The two backends which were
once created by accident (`stayserve` in `asia-southeast1` and
`myfirstapp-us` in `us-central1`) had their automatic rollouts switched
off and were then **deleted**, together with the Cloud Run services and
domains behind them. `firebase apphosting:backends:list --project
myfirstapp-fa30f52b` now returns an empty table, so no *App Hosting -
Rollout* check can appear on a push any more. Firebase Hosting is the only
serving target of the web app.

---

## 3. Cloud Functions

### 3.1 Install dependencies

```bash
cd functions
npm ci --engine-strict
```

The OTP implementation deliberately adds **zero new npm dependencies** — it
uses the global `fetch` available in Node 18+, so only `firebase-admin` and
`firebase-functions` are required.

> **Why `functions/package.json` contains overrides:** `firebase-admin`
> 14.5.1 accepts `@firebase/database-compat` 2.1.4 or newer, but release
> 2.1.8 raised that package's Node requirement to 24.12. Firebase Functions
> currently supports Node 22, not Node 24. The lock therefore keeps
> `@firebase/database-compat` 2.1.7 and `@firebase/database` 1.1.5, the
> newest pair that still supports Node 20/22. Do not remove those overrides
> without checking the transitive `engines` field under Node 22.

### 3.2 Type-check

```bash
cd functions
npx tsc --noEmit
```

### 3.3 OTP environment variables

The `sendOtp` cloud function picks a delivery provider based on which
environment variables are present. **Set at least one email provider** —
otherwise the OTP is written to the Cloud Function logs instead of being
delivered (useful for local testing, not for production).

> **Phone (SMS) verification is currently switched off**, because SMS costs
> money. A single flag controls the whole feature:
>
> | `REQUIRE_PHONE_OTP` | Behaviour |
> |---|---|
> | `false` (default, current) | `sendOtp` / `verifyOtp` **refuse** the `mobile` channel, so no SMS can leave the backend and nothing can be spent on one. `completeRegistration` requires only a verified **email address** and stores the phone number as optional contact information. |
> | `true` | The phone number becomes mandatory again and has to be OTP-verified. Requires an SMS provider to be configured as well. |
>
> Switching it back on is: set `REQUIRE_PHONE_OTP=true`, configure an SMS
> provider, redeploy, and re-enable the phone step in the app
> (`register_screen.dart` and `role_selection_screen.dart`).

#### Email — pick one

| Variable | Required | Description |
|----------|----------|-------------|
| `BREVO_API_KEY` | yes (for Brevo) | Brevo API key — **the provider in production** |
| `BREVO_FROM_EMAIL` | optional | Overrides `OTP_FROM_EMAIL` for Brevo |
| `SENDGRID_API_KEY` | yes (for SendGrid) | SendGrid API key with "Mail Send" permission |
| `RESEND_API_KEY` | yes (for Resend) | Resend API key |
| `OTP_FROM_EMAIL` | recommended | Verified sender address, e.g. `no-reply@stayserve.app` |
| `OTP_FROM_NAME` | optional | Sender display name (defaults to `StayServe`) |

> **Provider order is SendGrid → Resend → Brevo.** The first one whose key is
> present wins, so if you switch providers you must **delete the old key**
> from `functions/.env` — a leftover `RESEND_API_KEY` silently keeps taking
> precedence over Brevo.
>
> **Brevo is the cheapest option that works without a domain**: you only
> verify a sender *email address* (Brevo mails you a confirmation link) and
> you can then send to anyone. Resend and SendGrid both need a verified
> domain, and Resend's `onboarding@resend.dev` sender only delivers to the
> address registered on the Resend account — useless for real users.

#### Mobile / SMS — pick one

| Provider | Variables |
|----------|-----------|
| Twilio | `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, `TWILIO_FROM_NUMBER` |
| Fast2SMS | `FAST2SMS_API_KEY` (optional `FAST2SMS_SENDER_ID`, default `TXTLNS`) |
| MSG91 | `MSG91_AUTH_KEY`, `MSG91_TEMPLATE_ID` |

| Variable | Required | Description |
|----------|----------|-------------|
| `DEFAULT_COUNTRY_CODE` | optional | Country code added to a bare 10-digit mobile number (default `91`) |

> SendGrid/Resend need a **verified domain or sender**. Twilio needs a
> **trial-capable or purchased number**. Fast2SMS and MSG91 are the easiest
> fit for Indian 10-digit numbers.
>
> **Country codes matter.** A user typing `9876543210` is stored and sent as
> `+919876543210`. Without `DEFAULT_COUNTRY_CODE` the SMS provider would
> receive an unrouteable 10-digit number and the message would never arrive.

### 3.4 Set the variables

Copy `functions/.env.example` to `functions/.env` and fill it in:

```bash
cd functions
cp .env.example .env
```

```bash
# functions/.env
BREVO_API_KEY=xkeysib-xxxxxxxxxxxxxxxx
OTP_FROM_EMAIL=you@gmail.com
OTP_FROM_NAME=StayServe
DEFAULT_COUNTRY_CODE=91
TWILIO_ACCOUNT_SID=ACxxxx
TWILIO_AUTH_TOKEN=xxxx
TWILIO_FROM_NUMBER=+15551234567
PLATFORM_UPI_VPA=shauryaprataprai461-2@oksbi
PLATFORM_UPI_NAME=StayServe
PLATFORM_FEE_PERCENTAGE=30
```

> `functions/.env` is git-ignored. `functions/.env.example` documents every
> variable and is safe to commit.
>
> `functions:config:set` still works for older runtimes, but `.env` is the
> supported way on the Functions v2 runtime.

### 3.5 Payment environment variables

The payment functions build the UPI intent **server side**, so the payee and
the amount cannot be tampered with by a modified client. Configure them with:

| Variable | Default | Description |
|----------|---------|-------------|
| `PLATFORM_UPI_VPA` | `shauryaprataprai461-2@oksbi` | The UPI address that receives **every** payment collected through the app |
| `PLATFORM_UPI_NAME` | `StayServe` | Payee name shown inside the UPI app |
| `PLATFORM_FEE_PERCENTAGE` | `30` | Percentage of the monthly rent charged as the platform fee |

```bash
# functions/.env
PLATFORM_UPI_VPA=shauryaprataprai461-2@oksbi
PLATFORM_UPI_NAME=StayServe
PLATFORM_FEE_PERCENTAGE=30
```

> **Keep `PLATFORM_UPI_VPA` in sync with `AppConstants.platformUpiVpa`** in
> `lib/core/constants/app_constants.dart`. The client asserts that the VPA
> returned by the server matches its own constant and aborts the payment if it
> does not — a misconfigured server therefore fails loudly instead of
> silently redirecting the money.

### 3.6 Deploy

Use this order — the stricter rules require the registration marker, so the
legacy profiles have to be backfilled **before** the rules are deployed:

```bash
cd ~/Desktop/StayServe
firebase login
firebase use myfirstapp-fa30f52b

node tools/backfill_registration.mjs --apply    # dry run first, without --apply
node tools/backfill_rooms.mjs --apply           # dry run first, without --apply
firebase deploy --only functions
firebase deploy --only firestore:rules,firestore:indexes
firebase deploy --only storage
```

Or only the OTP + payment surface, while iterating:

```bash
firebase deploy --only \
  functions:sendOtp,functions:verifyOtp,functions:registerUserRole,functions:completeRegistration,\
  functions:createUpiPayment,functions:submitPayment,functions:verifyPayment
```

> The `predeploy` hook in `firebase.json` runs `npm --prefix functions run
> build`, so the TypeScript is compiled automatically. The new composite
> indexes for the `payments` collection are **required** — without them the
> admin payments list and the student payments list fail with
> "The query requires an index". Deploy them with
> `firebase deploy --only firestore:indexes`.

### 3.7 Firebase App Check (staged rollout)

The Android and iOS clients activate App Check automatically. Callable
enforcement is controlled by one environment variable and is **off by
default** so an unregistered provider cannot take the API offline:

```dotenv
# functions/.env
APP_CHECK_ENFORCE=false
```

Register the Android/iOS apps, release providers and debug tokens first. Set
the value to `true` and redeploy the functions only after every supported
client has a valid token. Firestore and Storage enforcement are separate
Firebase Console settings and must only be enabled after the callable rollout
has succeeded.

The complete rollout and rollback checklist is in
[`docs/APP_CHECK_ROLLOUT.md`](docs/APP_CHECK_ROLLOUT.md).

> **The iOS simulator has no attestation.** The simulator supports neither
> App Attest nor DeviceCheck, so the log of the app shows
> `AppCheck failed: … DeviceCheckProvider is not supported on current
> platform and OS version`. That is a limitation of the simulator, not a
> defect of the app: the activation is a best effort, the app carries on and
> the requests are only refused when the enforcement is switched on in the
> Firebase console.

### 3.8 Forced updates, update links and maintenance

The app reads these Firebase Remote Config parameters on the splash screen
before login:

| Parameter | Example | Meaning |
|---|---|---|
| `min_app_version` | `1.0.4` | Plain dotted version (`x.y.z`). The update dialog appears when the installed app is older than this. |
| `force_update` | `true` | With `min_app_version`, turns the dialog into a non-dismissible **Update Required** gate (barrier tap and Android system back are blocked). |
| `latest_version` | `1.0.4` | Informational latest version. |
| `update_message` | `Please update…` | Text shown in the update dialog. |
| `update_url_android` | `https://play.google.com/store/apps/details?id=com.stayserve.stayserve` | Opened by **Update Now** on Android only. Never used on iOS. |
| `update_url_ios` | `https://apps.apple.com/app/id…` | Opened by **Update Now** on iOS only. Never used on Android. |
| `maintenance_mode` / `maintenance_message` | `false` / `…` | Shows the "Under Maintenance" dialog when `true`. |

Remote Config fetches at most every **5 minutes** (`remoteConfigMinimumFetchInterval`
in `lib/firebase/remote_config/remote_config_service.dart`); a cached value
still applies immediately, and malformed versions fail open instead of
crashing or locking users out. If `update_url_android` or `update_url_ios`
is empty, the app shows a message naming the right store and does **not**
open the other platform's link.

**Active production setting (2026-12-25):** `min_app_version=1.0.4`,
`latest_version=1.0.4`, `force_update=true`,
`update_url_android=https://github.com/KneelMortals/StayServe/releases/latest`
(the GitHub release page — switch it to the Play Store URL once that listing
exists), `update_url_ios` empty until an iOS build is distributed, and
`MIN_APP_VERSION=1.0.4` in `functions/.env`. The 1.0.4 client passes both
gates; 1.0.3 and older clients get the forced-update dialog and their
callables are rejected with `failed-precondition`.

**Turn a forced update on (client-side gate):**

1. Publish the new release first — users must have somewhere to download it.
2. Edit Firebase Console → Remote Config (or `remoteconfig.json` and
   `firebase deploy --only remoteconfig`). Use **plain `1.0.4`**, not
   `v1.0.4` and not `1.0.4+5`.
3. Set `min_app_version` to the new version, `force_update` to `true`,
   fill `update_url_android` (and `update_url_ios` once the iOS listing
   exists), and update `update_message`.
4. Publish the Remote Config template. Devices pick it up on their next cold
   start after the 5-minute fetch interval; reinstall/clear data fetches
   immediately.

**Optional server-side hard gate:** stock old clients can otherwise still
call Cloud Functions by bypassing the UI, and the client gate fails open
when Remote Config is unreachable. Every callable request from this version
carries a small metadata envelope (`__stayserve: {clientVersion, platform}`)
that `functions/src/appCheck.ts` removes before the handler runs. Set
`MIN_APP_VERSION` (and optionally `MIN_APP_VERSION_ANDROID`,
`MIN_APP_VERSION_IOS`, `MIN_APP_VERSION_WEB`) in `functions/.env`, then
redeploy the functions:

```dotenv
# functions/.env — only after the new version is downloadable
MIN_APP_VERSION=1.0.4
```

Older versions — and raw callers with no version metadata — then receive
`failed-precondition` ("This version of StayServe is no longer supported…").
Leave the variable empty to disable the server gate. This is still not a
cryptographic boundary: a modified client can forge its version string, and
direct Firestore reads/writes do not pass through callables. The release
steps above still apply; never set the minimum before the new artifact is
live.

---

## 4. What the OTP functions do

| Function | Callable | Purpose |
|----------|----------|---------|
| `sendOtp` | yes | Issues a 6-digit code for an email or mobile number |
| `verifyOtp` | yes | Validates a code and marks the contact verified |
| `completeRegistration` | yes | Completes sign-up: re-checks **both** OTPs server side and writes the profile |
| `registerUserRole` | yes | Lets a signed-in user claim `student` / `owner` after email verification |

Security properties:

* Codes are stored **SHA-256 hashed with a per-code random salt** — the
  plaintext never touches Firestore.
* **5 minute** expiry.
* **30 second** cooldown between sends, **5 sends per hour** per contact.
* **5 verification attempts**, then the code is invalidated.
* Comparison uses `crypto.timingSafeEqual` (constant time).
* The `otpCodes` collection is locked down in `firestore.rules`
  (`allow read, write: if false;`) — only the Cloud Functions can touch it.
* `registerUserRole` only allows `student` and `owner`; `admin` still has to
  be granted by an existing admin through the `setUserRole` callable.
* `completeRegistration` **requires a verified mobile number**. The phone
  number on the profile is the one the server checked, so a modified client
  cannot register with an unverified number. The app also invalidates the
  verification whenever the email or phone field is edited.

### 4.1 Firebase phone sign-in test numbers

The Firebase phone provider (used by the phone sign-up screen) carries test
phone numbers, so the flow can be exercised without a SIM and without a fee:

| Number | Code |
|---|---|
| `+16505550100` | `123456` |
| `+16505550101` | `123456` |
| `+16505550102` | `123456` |
| `+16505550103` | `123456` |
| `+16505550104` | `123456` |

A test number never receives a real SMS; the code is accepted by Firebase
directly. Test accounts are disposable — remove them with the Firebase
console or the Admin SDK after a test run.

The Identity Platform config also authorizes the custom domains
`stayserve.co.in` and `www.stayserve.co.in`, so a Google sign-in or a phone
sign-in on the live domain is not refused with `auth/disallowed-domain`.

#### The reCAPTCHA of the phone provider

The browser sign-in of the Firebase phone provider uses the **classic**
reCAPTCHA path. The backend hands out its site key with
`GET identitytoolkit.googleapis.com/v1/recaptchaParams`, and the Firebase JS
SDK loads it automatically. No key has to be configured for it, and the phone
sign-up works in the browser out of the box.

The **reCAPTCHA Enterprise** integration of the Identity Platform (the bot
protection of the phone and the email provider) is **off**
(`phoneEnforcementState: OFF`, `emailPasswordEnforcementState: OFF`). It has
to stay off until it is enabled from the Firebase console:

> Firebase Console → Authentication → Settings → reCAPTCHA → **Enable
> reCAPTCHA Enterprise**.

The console provisions the score-based keys of the project itself (one for
the web, one for Android, one for iOS). The REST API of the Identity Platform
cannot do this: a request which uploads a key of your own
(`recaptchaConfig.recaptchaKeys`) is answered with `INVALID_SITE_KEY`, and a
request without a type is accepted but stores the entry **without the key**,
which makes the browser fail with `recaptcha key is empty`. The keys of the
project are used by the **App Check** provider of the web build instead; see
[`docs/APP_CHECK_ROLLOUT.md`](docs/APP_CHECK_ROLLOUT.md).

The phone provider keeps working while the integration is off. Turn it on only
after the console has provisioned the keys, and check
`GET identitytoolkit.googleapis.com/v2/recaptchaConfig?clientType=CLIENT_TYPE_WEB&version=RECAPTCHA_ENTERPRISE`
for a `recaptchaKey` before a release.

#### The wording of the phone code

The code which the **Firebase Auth phone provider** sends cannot be given a
wording. Google builds it from its own template:

```
%LOGIN_CODE% is your verification code for %APP_NAME%.
```

That field is **read only** in the Identity Platform API (`"readOnly": true` in
the discovery document of `identitytoolkit`), the console offers no editor for
it, and a `PATCH` is accepted but silently ignored. What can be seen is the
value which fills `%APP_NAME%`:

| Where the app runs | The name in the message |
|---|---|
| An Android app which is installed **from Google Play** | the name of the Play listing |
| A sideloaded Android build, or the web build without a custom domain | the name of the default Hosting site (`myfirstapp-fa30f52b`) |
| The web build on the custom domain | `stayserve.co.in` |

So a code which carries `myfirstapp` is the normal result of a build which is
**not** installed from Google Play. There are three ways to get the name of the
product into the message:

1. **Publish the app on Google Play** with the title *StayServe*. A build
   which is installed from Play then receives the name of the listing. This
   also needs the Play App Signing enrolment.
2. **Set the public-facing name of the project** in the console
   (Authentication → Settings → General → *Public-facing name* = `StayServe`).
   The mail templates of Firebase Auth use it.
3. **Let StayServe send the code by itself.** The backend supports Twilio,
   Fast2SMS and MSG91 and sends
   `"<code> is your StayServe login OTP."` — the wording of the product, with
   no technical name in it. It needs a sender: put the key into
   `functions/.env` and set `REQUIRE_PHONE_OTP=true` (see §3.3).

`npm run phone:branding` prints the state of both: the template of Firebase
Auth, the name of the default Hosting site and the messages of the backend.

### 4.1 What the payment functions do

| Function | Callable | Purpose |
|----------|----------|---------|
| `createUpiPayment` | yes | Builds the UPI intent — **the server decides the payee and the amount** |
| `submitPayment` | yes | Records the UTR the student paid with, in the `submitted` state |
| `verifyPayment` | yes | **Admin only.** The single place where `advancePaid` becomes `true` |

The full money and booking flow is:

```
student requests room      → joinRequests.status = pending
owner accepts              → joinRequests.status = ownerConfirmed
student confirms           → joinRequests.status = studentConfirmed
payer submits the fee      → payments.status      = submitted
admin verifies the UTR     → payments.status      = verified
                             joinRequests.status  = adminReviewed
                             joinRequests.advancePaid = true (when money is due)
                             commission invoice created
                             room currentOccupancy incremented
```

`adminReviewed` is the joined-room state. **Payment submission alone does not
activate a booking.** It records a reference for an admin to verify; it does
not create an invoice, change occupancy or make the room appear in the
student's joined rooms. `verifyPayment(approve=true)` is the single normal
activation transition and performs the request, payment, invoice and occupancy
changes atomically. Rejecting a submitted payment restores the payable state;
only a legacy booking that was already active releases occupancy when it is
rejected.

Security properties:

* The **amount** is recomputed by the server from `monthlyRentAtJoin` — the
  client cannot choose what it pays.
* The **payee** comes from `PLATFORM_UPI_VPA` — the client cannot redirect
  the money to another account.
* `submitPayment` never marks a payment as paid; it only records the
  reference in the `submitted` state. A transaction reference may only be used
  once.
* `verifyPayment` checks the caller's **live** Firestore administrator
  profile (`role == admin`, `isActive == true` and a completed registration).
  A stale `admin` custom claim alone is not sufficient.
* `firestore.rules` blocks clients from writing the payment fields on
  `joinRequests` (`advancePaid`, `advanceAmount`, `advancePaymentReference`,
  `advancePaymentMethod`, `advanceUpiTransactionId`, `advancePaidAt`,
  `advancePaymentStatus`) and makes the `payments` collection
  write-only for the Cloud Functions.
* `adminReviewRequest` cannot activate a booking. It is only an idempotent
  acknowledgement for an already active booking or a rejection path for a
  request that was never paid.


### 4.2 Testing without a delivery provider

With no provider configured, the code is logged instead of being sent:

```
[OTP] No delivery provider configured for email. Code for user@example.com is 123456 (expires in 5 min).
```

Read it with:

```bash
firebase functions:log --only sendOtp
```

> The `firebase functions:log` output contains ANSI/spinner noise, so a
> `grep -oE '[0-9]{6}'` can pick up digits from the timestamp or the phone
> number instead of the code. Prefer a targeted match:
>
> ```bash
> firebase functions:log --only sendOtp -n 5 \
>   | sed -nE 's/.*Code for \+?[0-9]+ is ([0-9]{6}).*/\1/p' | tail -1
> ```
>
> Note that the number in the log is the **normalised** one
> (`9876543210` → `+919876543210`), and that Cloud Logging ingestion lags by
> a few seconds — read the log only *after* the entry has appeared.

In this mode `sendOtp` answers with `delivered: false`. The app reacts to
that: instead of claiming "we sent you a code" it shows a warning banner
("We could not deliver the email/SMS") with a retry button, so a user is
never left waiting for a message that was never sent.

### 4.3 Firebase Dynamic Links

Firebase shut the **Dynamic Links** service down on 25 August 2025. Three
Authentication features were affected by the shutdown:

1. the email-link sign-in of a mobile app (the passwordless mail with the
   "Continue" link),
2. the OAuth flow of an Android app which uses an old version of the
   Authentication SDK,
3. the OAuth support of a Cordova web app.

**StayServe uses none of them.** The app signs in with an email and a
**password**; the mail with a code comes from the own Cloud Functions and
carries no link at all. The Android app pins the Firebase Authentication
SDK **23.1.0**, which replaced the dynamic-link OAuth flow with
`startActivityForSignInWithProvider`, and the iOS app uses the
`FIROAuthProvider` of the native SDK. The app is a Flutter app and has no
Cordova part.

The project itself confirms this:

| What | State |
|---|---|
| the email provider | `passwordRequired: true` — the passwordless email-link provider is **not** enabled |
| the accounts of the project | 7 real accounts, **none** of them signed in with an email link |
| the email-action domain | `mobileLinksConfig` is empty — no dynamic-link domain |
| the password-reset link | `https://<project>.firebaseapp.com/__/auth/action?mode=resetPassword&…` — a hosted action handler, **not** a `page.link` URL, and it answers with HTTP 200 |

The check is automated and can be repeated at any time:

```bash
node tools/check_dynamic_links.mjs
```

The script reads the sources, the configuration of the project, the
accounts and the password-reset link of the project, and it exits with an
error when something depends on a dynamic link. The Dart test
`test/dynamic_links_test.dart` makes sure that no dynamic link comes back
into the app.

> **The setting `mobileLinksConfig.domain` cannot be written yet.** The
> Identity Platform only accepts a domain whose DNS is verified, and the
> records of `stayserve.co.in` are not added at the registrar yet (see
> section 9). The setting is only needed for the passwordless email-link
> sign-in, which the app does not use — the password reset works through
> the hosted action handler.

> **Should the passwordless email sign-in ever be added**, it must not use
> Dynamic Links. The mail then carries an **Action Link** (Firebase
> Dynamic Links → App Links / Universal Links), the project needs an
> `actionHandlerSettings` with the domain of the app, and
> `mobileLinksConfig.domain` has to point to a Hosting or a verified custom
> domain. The code-based mail of the own Cloud Functions is the simpler
> path and is what the app uses today.

---

## 5. Firestore rules

`firestore.rules` is deployed with:

```bash
firebase deploy --only firestore:rules
```

Key collections: `users`, `rooms`, `joinRequests`, `payments`,
`commissionInvoices`, `notifications`, `conversations` (+ `messages`
subcollection), `settings`, `publicSettings`, `roomReviews`, `otpCodes`,
`otpSendQuota`, `paymentReferences`, `joinRequestLocks`, `system`.

### 5.1 What is server-owned

The rules deny every client write that could forge money, occupancy or
membership. The corresponding work happens in a Cloud Function that checks the
**live** profile of the caller:

| Collection / field | Client may | Server owns |
|---|---|---|
| `users/{uid}` | read own profile, write `name`, `phone`, `profileImage`, `fcmToken`, `savedRooms`, `pincode`, `updatedAt` | `role`, `isActive`, `registrationCompleted`, the whole document **delete** |
| `rooms/{roomId}` | create a listing as a **draft** (`status: draft`, `currentOccupancy: 0`), edit the listing fields | the publication of the listing (`status: available`), every other `status` / `currentOccupancy` value, the document **delete** |
| `joinRequests/{id}` | read own/own-room requests | **everything** — create, update and delete |
| `payments/{id}` | read own/own-room payments | **everything** — write |
| `commissionInvoices/{id}` | live admin may set `status` + bookkeeping | create, delete, amount, rent, parties |
| `notifications/{id}` | read own, set the read bookkeeping | create, content, routing, **delete** |
| `conversations/{id}` | two-party conversations, own messages | the participant list, the conversation id, the creation time |

The callables that replace those client writes:

| Callable | Who may call it | What it does |
|---|---|---|
| `publishRoomListing` | live owner of the listing | publishes a finished draft (`status: available`); refuses a draft whose private location is missing or whose photos are not committed |
| `setRoomListingAvailability` | live owner of the listing | changes `rooms.status` only (never publishes a draft) |
| `adminSetRoomListingStatus` | live admin | changes `rooms.status` of any listing |
| `deleteRoomListing` | live owner (own listing) or live admin | cancels the open requests, keeps their history, removes the listing; refuses an active booking or a pending payment |
| `deleteNotification` | the owner of the notification | removes one notification |
| `verifyPayment` | live admin | activates the booking (request, payment, invoice, occupancy) atomically |
| `unbanUser` / `banUser` / `revokeUserTokens` | live admin | account state and token revocation |

Every one of them re-reads the profile of the caller, so a demoted or banned
administrator loses the access immediately — a stale custom claim is never
enough.

### 5.1.0 A listing is published only when it is complete

A new listing is created as a **draft**:

1. the client writes the room document with `status: draft` — the rules
   accept **only** that value on a create, so a client can neither publish a
   listing by itself nor pretend that it already has tenants;
2. the client stages and commits the room photos through the server-mediated
   callables;
3. the client stores the exact address through `setRoomPrivateLocation`;
4. the client calls `publishRoomListing`. The server verifies that the
   listing belongs to the caller, that the private exact location exists and
   that no staged photo is still uncommitted. Only then does it set
   `status: available`.

A draft is invisible to the student search (which only offers `available`
listings) and it cannot be booked, because the booking state machine
requires the same status. A listing whose photo upload or whose address
failed therefore never reaches a student — it is removed by the client
through the server-owned `deleteRoomListing` path.

A **live administrator** can still change the status of any listing through
`adminSetRoomListingStatus`. That is a deliberate, audited override of the
completeness check; use it only for a listing whose photos and private
location were checked by hand.

### 5.1.1 The listing fields a student searches by

The student search compares the listing status with an **equality**
(`status == available`). A Firestore equality query never matches a document
that does not have the field, so a listing without a status would be
invisible to every student — even though it is a valid listing.

Three things keep that from happening:

1. the create payload states `status: draft` and `currentOccupancy: 0`; the
   rules accept **only** that draft state on a create, so a client can never
   publish a listing by itself and can never pretend that it already has
   tenants;
2. the `onRoomCreated` trigger gives a listing the `available` default when a
   client left the status out (an older app version) and assigns the
   immutable listing generation;
3. the app filters the status **in Dart**, so a listing whose status is
   missing is still offered (a missing status means "available"), while an
   unknown status — a `draft` — is treated as *not* on the market.

A listing is published by the `publishRoomListing` callable, which sets
`status: available` once the listing is complete (see
[5.1.0](#510-a-listing-is-published-only-when-it-is-complete)).

Listings that were written before this rule existed are repaired with:

```bash
node tools/backfill_rooms.mjs          # dry run
node tools/backfill_rooms.mjs --apply  # write status/currentOccupancy
```

The script is idempotent, only fills in **missing** fields and uses the
document's `updateTime` as a precondition. A listing that is already
`inactive` or `occupied` keeps its status.

> **Status of this project:** the backfill has been applied — both listings
> now carry `status: available` and `currentOccupancy: 0`. A fresh dry run
> reports `Already complete: 2, Legacy candidates: 0`.

The end-to-end proof (a throw-away owner uploads a listing, a throw-away
student searches for it) runs against the deployed project:

```bash
node tools/verify_room_visibility.mjs
```

### 5.1.2 The registration marker

A profile is only a *live* account when it has
`registrationCompleted: true` **and** `isActive: true`. New accounts are
created by the `onUserCreate` trigger with `registrationCompleted: false` and
become usable when `completeRegistration` writes the marker.

Legacy profiles (created before the marker existed) are backfilled with:

```bash
node tools/backfill_registration.mjs          # dry run
node tools/backfill_registration.mjs --apply  # write the marker
```

The script is idempotent and uses the document's `updateTime` as a
precondition. A profile that explicitly says `registrationCompleted: false` is
a new, unfinished registration and is never backfilled; an explicit
`isActive: false` is never re-enabled.

> **Status of this project:** the backfill has been applied — the one legacy
> profile (`vALy1rgiCGPWNOrKqyPKBOyctQz2`, the admin) now carries
> `registrationCompleted: true`. A fresh dry run reports
> `Already complete: 1, Legacy candidates: 0`, so re-running it is a no-op.

For a staged rollout the rules also understand an optional migration switch
that only the Admin SDK can write:

```
system/registration
  legacyMode: true
  legacyCutoff: <timestamp>
```

While `legacyMode` is true, a profile that was created **before** the cutoff
and has neither marker may still be used. Set `legacyMode: false` when the
backfill is complete — from that point on a missing value is always denied.

### 5.1.3 The support channels

Every student and every owner can write to the support team from **Help &
Support** in the profile. The screen never shows an address of an owner or
of an administrator - the question only goes to the platform.

The thread is written by the server only:

| Callable | Who may call it | What it does |
|---|---|---|
| `startSupportConversation` | live student or live owner | creates (or continues) the **one** support thread of the account and writes the message, the preview and the unread counters |
| `sendAdminMessage` | live admin | answers in a support thread (`conversationId`) or writes the first message of an existing thread |
| `markAdminSupportConversationRead` | live admin | clears the unread counter of a support thread |
| `listAdminSupportConversations` | live admin | lists **all** support threads of the platform |

The thread of an account is `SUPPORT-<sha256("support:"+uid)>`, so a second
question continues the first one. The documents are ordinary conversations:
the participant list holds the account and the opaque identity
`adminIdentities/support/profile`, so no raw administrator uid ever reaches
a tenant.

The real administrator, the account which asked for help and the
administrator who answered last are kept in the server-only collection
`adminSupportConversationOperations`. The rules use it to decide whether a
conversation really is a support channel - but **every live administrator**
may read and list **every** support channel, because the support team
answers as a team and an administrator who picks up somebody else's question
has to see the whole thread.

The clients write nothing into a support channel themselves: the rules deny
every client write of a support conversation and of its messages, so a
preview, an unread counter or the participant list cannot be forged.

The **Messages** section of the student, of the owner and of the
administrator lists the conversations of the account (the administrator sees
every support thread of the platform).

### 5.2 Testing the rules locally

The rules are covered by automated test suites that run against the local
Firestore and Storage emulators:

```bash
cd ~/Desktop/StayServe
tools/test_firestore_rules.sh
tools/test_storage_rules.sh
```

The Firestore suite exercises 170 allow/deny assertions (the account state,
profile writes, room fields and image lists, server-owned booking/payment/
invoice collections, notification bookkeeping, two-party messaging, capacity
guards and the migration switch). The Storage suite starts Firestore and
Storage together and exercises 30 assertions covering owner isolation, live
role changes, admin isolation, image type/size validation, deletes and the
production two-document-access invariant. Both suites print a summary and exit
with a non-zero status if an assertion fails.

### 5.3 Testing the *deployed* rules

The emulator cannot reproduce every production behaviour (see gotcha 3
below), so the deployed rules are verified against the real project:

```bash
cd ~/Desktop/StayServe
node tools/production_rules_check.mjs
```

The script creates a **throw-away account**, turns it into a live owner
through the server-side channel (the Firebase CLI OAuth token, exactly like
the backfill script) and then exercises the allow/deny paths with the
account's own ID token — the same token the app uses. Everything it created
is removed again, including the account.

Run it after every rules deployment. It needs `firebase login` (no
service-account key) and it **writes to the production database**: the
throw-away account, its profile, one notification and two complete
public/private room listings are created and deleted again.

> **Current status:** the rules are deployed and the script reports
> **46 passed, 0 failed** against the real project (it creates the throw-away
> account, promotes it through the server-side channel, creates two complete
> public/private listings, exercises the critical allow/deny paths and removes
> every listing, profile, notification and completed cleanup-job artifact
> again — the database is verified clean afterwards).
>
> The listing assertions are:
>
> | Assertion | Rule |
> |---|---|
> | an owner may create their own room (without the server-owned fields) | the create may leave `status` / `currentOccupancy` out |
> | an owner may send the initial server-owned state on create | only `available` / `0` are accepted on the create |
> | an owner may NOT create a room that is already occupied | a client cannot publish a listing as occupied |
> | an owner may NOT change the listing status directly | `setRoomListingAvailability` owns it |
> | an owner may NOT change the occupancy counter directly | the booking state machine owns it |
> | an owner may NOT delete a room directly | `deleteRoomListing` owns it |

> **Three gotchas when editing `firestore.rules`:**
>
> 1. The rules language has **no `if` statements** — a function body may only
>    contain `let` declarations and a single `return` expression. Use `&&`,
>    `||` and the ternary operator instead.
> 2. `old` and `new` are **reserved words** — name your `let` variables
>    `fromStatus` / `toStatus` instead.
> 3. **Reading a missing key of a map raises an evaluation error.** Always
>    read an optional custom claim through `get()`:
>
>    ```r
>    // WRONG — errors for every account without the claim
>    request.auth.token.admin == true
>
>    // RIGHT
>    request.auth.token.get('admin', false) == true
>    ```
>
>    This one is dangerous because the **emulator hides it**: the emulator's
>    CEL turns `error || true` into `true`, so a rule that is broken in
>    production still passes every emulator test. The production engine
>    propagates the error, and the whole rule is denied. That is exactly
>    what happened with `isAdmin()`: because a freshly registered account
>    has no `admin` claim yet (the claim is attached asynchronously by the
>    `onUserCreate` trigger), **every** rule that mentioned `isAdmin()` was
>    denied for regular users — including the join-request update and the
>    payment list. The test suite now lints `firestore.rules` for direct
>    accesses to optional claims, because the emulator alone cannot detect
>    this class of bug.
>
> The emulator reports the first two mistakes as
> `Error compiling rules: L<line>:<column> Unexpected 'if'`, which is easy to
> miss because it only surfaces when the first request hits the emulator.

### 5.4 Production core-flow smoke test

The deployed-rules check proves individual allow/deny paths. The separate
core-flow script proves that those paths still work together in production:

```bash
cd ~/Desktop/StayServe
node tools/production_core_flow_smoke.mjs
```

It creates one disposable live owner, one disposable live student, one
server-mediated room photo, one public/private listing, one booking request,
one verified conversation and one message. The disposable accounts complete the
**real** Firebase phone challenge (`PhoneAuthProvider`): the server records
the proof itself and publishes the signed `stayServeVerifiedPhone` claim
which the Firestore and Storage rules evaluate. An Admin-provisioned phone
number is **not** a proof and is never accepted. The listing is created as a
draft and published by the `publishRoomListing` callable, which verifies that
the private exact location exists and that every staged photo was committed.
Room photos are created through
`stageRoomPhoto` and `commitRoomPhotoChanges`; the client never writes a
Storage object or publishes an image URL.

The script then exercises owner create/edit, the private-location callable,
student-only booking, owner approval, student confirmation, the accepted-student
visit details, messaging, listing deletion and both account-deletion triggers.
It deletes the listing through `deleteRoomListing`, deletes both Auth accounts,
removes the completed account-deletion job tombstones and verifies that no
disposable profile, request, lock, conversation, notification, private location,
room-media operation, quota, cleanup job or Storage object remains.

The command needs `firebase login` and deliberately writes disposable
production data while it runs; every artifact is removed before the command
exits. It was not run as part of the source-only security review. If callable
App Check enforcement has been enabled, export a valid token before running it:

```bash
export STAYSERVE_APP_CHECK_TOKEN="..."
export STAYSERVE_REQUIRE_APP_CHECK=1
node tools/production_core_flow_smoke.mjs
```

The `STAYSERVE_REQUIRE_APP_CHECK=1` setting makes every live callable probe
fail before it creates test data when the token is missing.

### 5.5 Storage rules

`storage.rules` is deployed with:

```bash
firebase deploy --only storage
```

The rules read the **live** Firestore profile of the caller — a custom claim
alone is not enough, because a demoted admin keeps the old claim until the
token expires:

* `rooms/{ownerId}/{roomId}/{fileName}` may be read by every live,
  registered account, but **all client writes are denied**. The
  server-mediated room-photo callables validate the live owner, listing,
  image bytes, quota, trusted bucket and exact owner/room path before the
  Admin SDK writes the object;
* `admin/{fileName}` may be read and written only by a live administrator;
* every other client read and write is denied. An unknown Storage path is not
  a compatibility escape hatch, and an administrator cannot overwrite or
  delete an owner's room image through the Storage API.

The Flutter app does not link the Firebase Storage client SDK. Room-photo
bytes travel to the callable layer and Storage writes use the Admin SDK, so
there is no dormant client upload API which could bypass the server-owned
room-photo protocol.

The rules are **fail-closed**: a profile without `registrationCompleted: true`
or with `isActive: false` has no access at all. Backfill the legacy profiles
(section 5.1.2) before the first deployment of these rules.

### 5.6 Storage bucket CORS for the web client

Storage rules and bucket CORS are separate Firebase configurations.
`firebase deploy --only storage` updates the rules but **does not update the
bucket's CORS metadata**. The Flutter web client needs CORS response headers
to decode room photos; mobile clients work without them.

The checked-in policy is `storage.cors.json`. It permits read-only `GET` and
`HEAD` requests from the published Hosting domains and the local Flutter-web
development origins on port 8080. Run local web development with
`flutter run -d chrome --web-port=8080`. Verify the live bucket without
changing it:

```bash
npm run storage:cors:check
```

After explicitly approving the production bucket change, apply the policy:

```bash
npm run storage:cors:apply
```

The apply command uses the bucket metageneration as a precondition, so it
fails instead of overwriting a concurrent bucket-metadata update. It changes
only CORS metadata; it does not modify Storage rules, room images, or Firestore
data.

### 5.7 Room-photo access policy

Room photos are **public media by design**. A prospective tenant has to be
able to see the picture of a room before the booking is accepted, so the
photo itself is not a secret. The access policy is therefore explicit about
what is protected and what is not:

| Asset | Visibility | Mechanism |
| --- | --- | --- |
| Room photo | Public to a holder of the URL | Per-object download token, minted by the server |
| Exact address | Owner and the accepted student only | Server-owned `roomPrivate/{roomId}` + `getRoomVisitDetails` |
| Coarse locality (city/state, rounded `geoCell`) | Public in `rooms/{roomId}` | Part of the public listing |

The rules which implement the policy:

* every room photo is written by the Admin SDK inside
  `stageRoomPhoto` / `commitRoomPhotoChanges`. A client write below
  `rooms/{ownerId}/{roomId}/…` is denied by the Storage rules, so an object
  path can never be forged or overwritten by a modified client;
* the download URL contains a **per-object, high-entropy token**
  (`roomPhotoDownloadToken`). It is not derived from the room id, the owner
  id or the file name, so the URL cannot be reconstructed from the listing
  and the objects cannot be enumerated;
* the server only accepts a URL which points at the trusted bucket, at the
  exact owner/room path and which carries the token of the staged operation.
  A URL which was injected into the listing by a client is rejected;
* deleting a photo removes the Storage object (the durable cleanup of an
  unreferenced or replaced photo). The download URL of a deleted object stops
  working, so the access is revoked together with the object;
* the exact address never travels with the photo. It lives in the
  server-owned private collection and is handed out only to an accepted
  student, which is covered by
  [`docs/PRIVATE_LOCATION_MIGRATION.md`](docs/PRIVATE_LOCATION_MIGRATION.md).

Consequence for operators: a room-photo URL is a bearer URL and must be
treated like any other public media URL. It is **not** a capability which
grants access to the address, to the booking data or to any account. If a
listing must not be visible at all, remove the listing — do not rely on the
photo URL being secret.

---

## 6. Building the app

```bash
cd ~/Desktop/StayServe
flutter pub get
flutter analyze lib     # expect: No issues found!
dart analyze lib test  # expect: No issues found!
flutter build apk --debug
```

Output: `build/app/outputs/flutter-apk/app-debug.apk`

Build and publish the web client separately:

```bash
flutter build web --release
npm run web:seo:check
firebase deploy --only hosting --project myfirstapp-fa30f52b
```

The web build selects the registered Web Firebase app automatically. The
canonical-domain, robots, sitemap, Search Console, and custom-domain cutover
procedure is documented in
[`docs/DOMAIN_AND_SEARCH_READINESS.md`](docs/DOMAIN_AND_SEARCH_READINESS.md).
Do not deploy Hosting until the approved custom-domain and canonical-origin
cutover is complete. The browser App Check provider is registered, so the web
release build carries the reCAPTCHA Enterprise key of the project:

```bash
flutter build web --release \
  --dart-define=FIREBASE_APPCHECK_RECAPTCHA_ENTERPRISE_SITE_KEY=6LdABDUuAAAAALANiAAsOKmI8DwqXO0G-LHu-4sB
npm run web:seo:check
firebase deploy --only hosting --project myfirstapp-fa30f52b
```

Without a key the client intentionally skips browser App Check; a build with
the key activates it.

### 6.1 The signed Android release

A distributable Android release must use the protected upload key. The key
lives outside the repository:

```text
~/.config/stayserve/stayserve-upload.jks     (PKCS#12)
~/.config/stayserve/release-signing.env      (the four values below)
```

Build with the four values in the environment:

```bash
set -a
source ~/.config/stayserve/release-signing.env
set +a

flutter clean

# `flutter clean` removes the **link** of the build folder, so the link has
# to be created again. Without it the next iOS build fails with the
# unhelpful message "Exited with status code 255" — see section 7.6.
bash tools/prepare_build_dir.sh

flutter build appbundle --release
flutter build apk --release --split-per-abi
```

A PKCS#12 store has **one** password for the store and its key, so
`STAY_SERVE_RELEASE_KEY_PASSWORD` is the same value as
`STAY_SERVE_RELEASE_STORE_PASSWORD`.

Verify the result before it is published:

```bash
APKSIGNER="$(find "$ANDROID_HOME/build-tools" -name apksigner -type f | sort -V | tail -1)"
for apk in build/app/outputs/flutter-apk/*.apk; do
  "$APKSIGNER" verify --print-certs "$apk" | sed -n 's/.*certificate SHA-256 digest: //p'
done
```

Every APK must show the fingerprint of the upload key
(`660919fa384fc4fd545ad727cd046d9e9f5dbad602451e349ad55dc90694748b`) and
never the fingerprint of the debug key.

#### Which APK a phone needs

`--split-per-abi` writes one small APK for every kind of processor. **The
files are renamed afterwards**, so every file in
`build/app/outputs/flutter-apk/` carries the name of the app and the folder
holds nothing else:

```bash
cd build/app/outputs/flutter-apk
rm -f ./*.sha1
mv app-arm64-v8a-release.apk StayServe-1.0.4-arm64-v8a.apk
mv app-armeabi-v7a-release.apk StayServe-1.0.4-armeabi-v7a.apk
mv app-x86_64-release.apk StayServe-1.0.4-x86_64.apk
```

| File | Size | For |
|---|---|---|
| `StayServe-1.0.4-arm64-v8a.apk` | 27.4 MB | **almost every phone** (Samsung, Xiaomi, OnePlus, Google, Realme — every phone of the last years) |
| `StayServe-1.0.4-armeabi-v7a.apk` | 25.8 MB | old phones (before ~2017) |
| `StayServe-1.0.4-x86_64.apk` | 28.8 MB | only the Android emulator on a computer with an Intel/AMD processor |

Every one of them is below the limit of **40 MB per device**. A **universal**
APK (one file for every processor) would be about 70 MB — it carries the
native engine of every processor. The app itself is not bigger: the phone
runs only its own part, so the space it takes on the phone is the same.

`build/app/outputs/bundle/release/app-release.aab` is **not** installed on a
phone: it is the file for Google Play (the Play Console splits it into the
right file for every phone itself).

The package name is `com.stayserve.stayserve`, the version is `1.0.4+5`, and
the name on the home screen is **StayServe**.

A phone which already has an earlier build of StayServe accepts the new file
over it (the signature is the same); Android asks first, and the answer has to
be **Install anyway**.

The per-device download size is checked with bundletool, exactly like the CI
does it:

```bash
java -jar bundletool.jar build-apks \
  --bundle=build/app/outputs/bundle/release/app-release.aab \
  --output=stayserve.apks \
  --ks="$STAY_SERVE_RELEASE_STORE_FILE" \
  --ks-pass="pass:$STAY_SERVE_RELEASE_STORE_PASSWORD" \
  --ks-key-alias="$STAY_SERVE_RELEASE_KEY_ALIAS" \
  --key-pass="pass:$STAY_SERVE_RELEASE_KEY_PASSWORD"
java -jar bundletool.jar get-size total --apks=stayserve.apks \
  | dart run tools/check_android_bundle_size.dart --max-bytes 40000000
```

#### The contents of the release APKs

A release APK has to carry the AOT library of the Dart code
(`lib/<abi>/libapp.so`) and the engine (`lib/<abi>/libflutter.so`). An APK
without them cannot start the app: the Flutter engine finds no code to run.

The size limit does **not** catch such an APK — it is *smaller* without the
library, so it passes the limit easily. The check below looks inside the
archives:

```bash
dart run tools/check_release_apk_contents.dart
```

The CI runs it after the build of the split APKs. When a build of this
machine produced such an APK, the state of the build folder was a mixture of
two builds; a build from scratch (`rm -rf build/app`) fixed it. The order of
the builds matters as well: the **App Bundle first**, the split APKs after
it — the same order as the CI uses.

#### The CI secrets

The CI uses the same key when the repository has these secrets:

| Secret | Content |
|---|---|
| `STAY_SERVE_RELEASE_KEYSTORE_BASE64` | the upload keystore, base64 encoded (`base64 -i stayserve-upload.jks \| tr -d '\n'`) |
| `STAY_SERVE_RELEASE_STORE_PASSWORD` | the password of the store |
| `STAY_SERVE_RELEASE_KEY_ALIAS` | the alias of the key (`stayserve-upload`) |
| `STAY_SERVE_RELEASE_KEY_PASSWORD` | the password of the key |

The prepared base64 file of this project is
`~/.config/stayserve/stayserve-upload.jks.base64`.

Without them the CI keeps the debug fallback and only validates the size.
With them the CI also checks that every release APK carries the fingerprint of
the upload key.

The upload key must be backed up in a private place and enrolled in **Play
App Signing**. Play then issues its own app-signing key; the SHA-1 of that
key has to be registered with the Firebase Android app, otherwise Google
sign-in fails in the published app.

There is **no `build_runner` step**. The models are hand-written, so code
generation is not part of the build.

The Cloud Functions are type-checked separately:

```bash
cd functions && npx tsc --noEmit   # expect: no output
```

### 6.2 The iOS build

The iOS part of the app is built and checked by the CI on every push:

```bash
flutter build ios --release --no-codesign
```

The job `ios` of the workflow `CI` runs it, and the test
`test/ios_auth_configuration_test.dart` checks the Google callback scheme
and the push entitlement before the build. The release build of the app is
about **59 MB**.

#### What is ready in the repository

| Part | State |
|---|---|
| the bundle id | `com.stayserve.stayserve` — the same in the Xcode project and in `GoogleService-Info.plist` |
| the app icons | every slot of `AppIcon.appiconset` with the exact size, **without** an alpha channel (App Store Connect refuses an icon with one) |
| the name under the icon | `StayServe` |
| the permissions | the location and the photo library are explained in `Info.plist` |
| the push notifications | the `aps-environment` entitlement is set for every configuration |
| the Google sign-in | the callback scheme of `REVERSED_CLIENT_ID` is registered |
| the export declaration | `ITSAppUsesNonExemptEncryption` is `false` — the app only speaks HTTPS |
| the deployment target | iOS 15.0 — the Flutter tool raises the target to 15.0 because a plugin needs it, and the repository carries that value so a build does not rewrite the project |
| the privacy manifests | the SDKs (Firebase, gRPC, GoogleUtilities, …) ship their own `PrivacyInfo.xcprivacy` and they are inside the built bundle |

`test/ios_release_readiness_test.dart` keeps every row of that table true.

#### What the owner has to do (an Apple account is needed)

1. **Join the Apple Developer Program** — it is a paid membership and the
   App Store release needs it.
2. **Open the project in Xcode** (`open ios/Runner.xcworkspace`), select the
   `Runner` target and choose the **Team** under *Signing & Capabilities*.
   Xcode then registers the bundle id `com.stayserve.stayserve` and creates
   the provisioning profile.
3. **Build the archive** on a machine with the team:

   ```bash
   flutter build ipa --release
   ```

   The `.ipa` lands in `build/ios/archive/Runner.xcarchive` (export it with
   *Distribute App* in Xcode, or with `flutter build ipa` directly).
4. **Upload the APNs key** (`.p8`, *Apple Developer → Keys*) in the Firebase
   console under *Project settings → Your apps → iOS → Push notifications*.
   Without the key the app builds and starts, but **no push notification
   arrives on iOS** — the Android build is not affected.
5. **Create the App Store Connect record**: the name, the privacy labels
   (location, photo library), the age rating, the export compliance answers
   and the screenshots for the iPhone 6.9" and 6.7" screens.

> **The App Attest provider of App Check needs the team as well.** App Check
> is not enforced for any service yet (see section 9), so the app starts
> and works without it.

### 6.3 The iOS simulator

The app can be walked through on the iOS simulator with one command:

```bash
bash tools/run_ios_simulator.sh          # the student
bash tools/run_ios_simulator.sh owner    # the owner
bash tools/run_ios_simulator.sh admin    # the admin
```

The script

1. boots an iPhone simulator,
2. grants the location permission (the native dialog of iOS cannot be
   answered by a test),
3. empties the keychain of the simulator — the session of the previous run
   lives in it and would survive the installation of the app,
4. creates a **disposable** account (`tools/disposable_account.mjs`),
5. runs the walkthrough (`integration_test/app_walkthrough_test.dart`): the
   app starts, gets past the location gate, signs in, opens **Messages**,
   opens the profile and sends a message to **Help & Support**,
6. writes the log of the app and the crash reports into
   `build/ios_simulator_report.txt`,
7. deletes the disposable account again — the production data stays untouched.

Two things are different on iOS and are handled by the walkthrough itself:

| What | Why |
|---|---|
| the keyboard is closed before the **Sign In** button is tapped | the keyboard of iOS is a part of the screen and covers the button — a tap would hit the keyboard and not the button |
| the location is typed by hand | the simulator has no GPS fix, so the app falls back to the pincode of the test |

The helper `tools/disposable_account.mjs` refreshes the access token of
the Firebase CLI itself when it is old, so the cleanup also works when the
CLI cannot reach the network.

> **The simulator needs the Xcode service.** `xcrun simctl` talks to
> `CoreSimulatorService`, which is only reachable from a normal login
> session. A script which runs inside a sandbox without one (a CI step, a
> tool without a session) gets "Unable to load CoreSimulatorService" — the
> run then has to happen in the Terminal of the user.

#### The build output has to lie outside the synchronised Desktop

The project lies in `~/Desktop`, and the Desktop is synchronised by iCloud
Drive. The file provider of iCloud marks every **folder** it creates inside
the synchronised area with the attribute `com.apple.FinderInfo`.

The Flutter tool copies the Flutter framework into
`build/ios/Debug-iphonesimulator/Flutter.framework` and signs it. A
framework is a **bundle** — it has an Info.plist — and `codesign` refuses a
bundle whose folder carries the Finder information:

```
resource fork, Finder information, or similar detritus not allowed
```

The tool removes the attributes of the **binary**, but not of the **folder**
around it. The build therefore fails with the unhelpful message
"Uncategorized (Xcode): Exited with status code 255" — the real reason is
only visible in the log of the tool.

Removing the attribute by hand does not help: the file provider adds it
again within a few seconds. The durable way is to build outside the
synchronised area, and the script `tools/prepare_build_dir.sh` does exactly
that — it replaces the `build` folder with a **link** to

```
~/Library/Application Support/StayServe/build
```

Everything keeps working as before: `flutter build`, `flutter drive` and
the scripts of the project all use the path `build`, and the link leads
them to the real folder. Only the place of the output changes. The link is
not part of the repository — the `build` folder is ignored by git anyway.

Both runners call the script themselves, so it is enough to run one of
them. To prepare the folder by hand:

```bash
bash tools/prepare_build_dir.sh           # prepare the folder
bash tools/prepare_build_dir.sh --check   # only report the state
```

The place of the output can be chosen with the variable
`STAYSERVE_BUILD_DIR`.

### 6.4 The Pixel 8 emulator

The app can be walked through on the Pixel 8 emulator with one command:

```bash
bash tools/run_android_emulator.sh          # the student
bash tools/run_android_emulator.sh owner    # the owner
bash tools/run_android_emulator.sh admin    # the administrator
```

The script

1. starts the AVD `Pixel_8` (an emulator which is already running is used
   as it is). When it starts the emulator, it **restarts the ADB server**
   once: a server which was started before the emulator does not know the
   key of the device, and the device stays `offline` forever,
2. waits until the device is **ready** — not only booted. The property
   `sys.boot_completed` is set while the package manager still starts, and
   an APK which is installed in that moment takes the device offline
   ("adb: device offline"). The script waits for the package manager and
   for three checks in a row without an interruption,
3. grants the location and the notification permission — the dialogs of
   Android are native and cannot be answered by a test,
4. creates **two** disposable accounts: the account of the role and an
   administrator (`tools/disposable_account.mjs`). The account of a student
   and of an owner gets a **verified** phone number: the server accepts only
   a phone-backed session as the proof of it, so the helper completes the
   challenge of one of the test numbers of Firebase and hands the session to
   the server (`syncAuthProfile`),
5. builds the app of the walkthrough **for the ABI of the device only**
   (`--split-per-abi`) and installs it by hand. The universal APK is three
   times as big and its installation is the part which breaks the ADB
   connection of the emulator most often — the Flutter tool gives up after
   the first attempt, so the script installs the app itself and retries,
6. runs the walkthrough (`integration_test/app_walkthrough_test.dart`):
   the app starts, gets past the location gate, signs in, opens
   **Messages**, opens the profile, sends a message to **Help & Support** —
   the administrator signs in, finds **every** support thread in the inbox
   of the admin area, answers the message, and the user sees the answer in
   the own thread,
7. installs the **release** app afterwards and starts it. The
   walkthrough runs a debug app — it carries the test itself — and a
   release build fails in ways a debug build does not (the tree shaking of
   the icons, the shrinking of the code). The script reads the log of the
   app and fails when the release app reports an error,
8. writes the log of the app and the crash reports into
   `build/android_emulator_report.txt`,
9. deletes both disposable accounts again — the production data stays
   untouched.

The emulator is an **ARM** image on this machine (`arm64-v8a`), so the
release build of the app which is installed on it is the one of
`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.

The release app of step 7 has to be **built with the upload key** — a build
without the four `STAY_SERVE_RELEASE_*` values falls back to the debug key,
and the fingerprint of the APK then differs from the one in the Play Store:

```bash
cd ~/Desktop/StayServe
set -a
source ~/.config/stayserve/release-signing.env
set +a
flutter build apk --release --split-per-abi
```

The sizes of the build of 2026-12-06: 25.6 MB (armeabi-v7a), 27.3 MB
(arm64-v8a), 28.7 MB (x86_64) — every one of them is below the limit of
40 MB per device, and the AAB is 70.4 MB.

### 6.5 The Firebase packages of the client

The FlutterFire packages are pinned **as a set**, without a range:

| Package | Version |
|---|---|
| `firebase_core` | 5.2.0 |
| `firebase_auth` | 7.1.0 |
| `cloud_firestore` | 7.2.0 |
| `firebase_messaging` | 17.1.0 |
| `firebase_app_check` | 0.5.2 |
| `cloud_functions` | 7.1.0 |
| `firebase_remote_config` | 7.1.0 |

Three things depend on it:

1. **Every Apple package of the set has to ask for the same Swift package of
   the Firebase Apple SDK.** Xcode's resolver rejects an app whose packages
   ask for different versions — that is what broke the iOS build before
   (`cloud_functions` asked for `3.14.0` while `firebase_remote_config`
   asked for `3.15.1`).
2. **The Dart side and the native side of a package have to be generated
   with the same Pigeon release.** Otherwise the two use different
   method-channel names, the native side never receives a request and every
   Firebase call dies with
   `PlatformException(channel-error, Unable to establish connection on channel.)`
   — the symptom was "Firebase failed to initialise" and the mysterious
   "auth issue" of the login screen.
3. **The releases of 2026-11-16 are the first ones which use AGP's
   built-in Kotlin.** The earlier releases apply the Kotlin Gradle Plugin,
   so the build printed

   ```text
   WARNING: Your app uses the following plugins that apply Kotlin Gradle Plugin (KGP): …
   ```

   and the build breaks as soon as Flutter removes the temporary support for
   the legacy plugin.

`test/flutterfire_release_train_test.dart` keeps all three of these true, so
a downgrade cannot sneak in through `flutter pub upgrade` or a hand-written
constraint.

#### The Android build and the Kotlin Gradle Plugin

Since AGP 9, AGP compiles the Kotlin sources of the app and of every Flutter
plugin itself. The project therefore

* does **not** declare `org.jetbrains.kotlin.android` in
  `android/settings.gradle.kts`,
* sets `android.builtInKotlin=true` and `android.newDsl=true` in
  `android/gradle.properties`, and
* uses the `kotlin { compilerOptions { jvmTarget = … } }` DSL instead of the
  old `android.kotlinOptions { … }`.

Both flags have to be set **explicitly**: the Flutter tool adds
`android.builtInKotlin=false` and `android.newDsl=false` to
`android/gradle.properties` by itself when the key is missing. With the flag
off, Flutter applies KGP to **every** plugin sub-project, and AGP then prints

```text
w: Deprecated 'org.jetbrains.kotlin.android' plugin usage
```

for each of them. `android.newDsl=false` is the opt-out of the new AGP DSL
and is deprecated as well — AGP 10 removes it.

#### The Firebase Auth pin and the Bill of Materials

The Android release of Firebase Auth **23.2.1** introduced an encrypted
session persistence backed by the Android Keystore. On affected devices the
key cannot be read after the app is closed, Firebase silently restores no
user, and StayServe sends the user to the login screen on every cold start.
The upstream regression is still open — the reports of the sign-out survive
the fix of 24.0.1 — so the last stable pre-encryption artifact stays pinned:

```kotlin
configurations.configureEach {
    resolutionStrategy.force("com.google.firebase:firebase-auth:23.1.0")
}
```

The pin puts the Auth artifact behind the **Bill of Materials** of the
FlutterFire train (35.2.0), which brings `firebase-common 23.0.0` and
`firebase-components 20.0.0`. That skew is safe:

* the registrar SPI of `firebase-components` is **unchanged** between 18.0.0
  and 20.0.0 — the public API of the two releases is identical;
* every member of `firebase-common` and `firebase-components` which
  `firebase-auth 23.1.0` uses still exists in the newer releases; and
* `firebase-common-ktx 21.0.0` — the only other artifact of the old line
  which is still on the class path — does not use any of them.

`android:allowBackup="false"` in the manifest keeps the device from
restoring the unreadable keyset in the first place.

The `firebase-components` artifact itself is **not** declared in
`android/app/build.gradle.kts`: the Bill of Materials already provides a
much newer one, and an older declaration would only be overridden by it.

#### The two deprecated calls which stay on purpose

* **App Check**: `activate()` takes the provider **classes** now
  (`AndroidDebugProvider`, `AndroidPlayIntegrityProvider`,
  `AppleDebugProvider`, `AppleAppAttestWithDeviceCheckFallbackProvider`) and
  its parameters were renamed (`webProvider` → `providerWeb`,
  `androidProvider` → `providerAndroid`, `appleProvider` → `providerApple`).
* **The push token**: `FirebaseMessaging.getToken()` and `onTokenRefresh` are
  deprecated in favour of the Firebase Installation ID. They stay on
  purpose: the server sends the pushes to `users/{uid}.fcmToken` with
  `messaging.send({token})`, and that field holds an FCM **registration
  token**. Switching the client to the installation ID without switching the
  server over would break every push message.

---

## 7. Troubleshooting

### 7.1 `Failed file name validation for file .../android12splash 3.png`

The Flutter tool occasionally leaves **duplicate files with a `" N"` suffix**
(e.g. `android12splash 3.png`, `Generated 2.xcconfig`,
`cloud_firestore-5.6.12 10`) behind when a previous run was interrupted. The
duplicates in `ios/Flutter/ephemeral` are symlink farms created by the Swift
Package Manager integration; the ones under `build/` are stale copies that AGP
then merges into the resource set, which makes `ParseLibraryResourcesTask`
fail because Android resource names cannot contain spaces.

Fix:

```bash
cd ~/Desktop/StayServe
rm -rf build
rm -rf ios/Flutter/ephemeral macos/Flutter/ephemeral
rm -rf .dart_tool/hooks_runner
flutter pub get
flutter build apk --debug
```

Check for leftovers at any time:

```bash
find . \( -type f -o -type l \) -name "* [0-9]*" | grep -v _backup_stray_generated
```

The 46 Dart files that were originally affected are preserved in
`_backup_stray_generated/` (git-ignored) rather than deleted, so they can be
inspected or restored if needed.

### 7.2 `flutter analyze` appears to hang

`flutter analyze` without a path scans the whole project tree, including the
multi-gigabyte `build/` directory, and can take a very long time on a cold
cache. Use the scoped form instead:

```bash
flutter analyze lib      # ~4 seconds
```

`dart analyze .` produces the same diagnostics for the whole project.

### 7.3 "Could not load requests" / "Could not load your requests"

The list of the join requests (owner) or of the bookings (student) is a
Firestore **listener**. A listener which is attached while Firebase Auth
replaces the account is evaluated with the token of the previous account, the
security rules refuse that read, and the listener would stay in its error
state for good — the screen showed "Could not load …" although the new
account is allowed to read the data.

The app recovers from this on its own:

* the lists watch the auth session, so they are rebuilt when the account
  changes;
* they are gated by the role of the live profile, so a listener is never
  attached for an account which cannot read the collection;
* a refused listener is attached again with a growing delay (five attempts);
* the reason — the identity and the claims of the token — is written to the
  log as `The listener "…" was refused`.

If the message is still there after the last attempt, the **Retry** button
rebuilds the list. The log line of the refusal says which account the read
was made with; a wrong uid or a missing `stayServeVerifiedPhone` claim is
the reason in that case.

### 7.4 The words of a screen are drawn on top of each other

Every screen of the sign-in flow must show its words on their own lines, on
every phone and with every font size. Three things broke that rule and are
fixed now:

* the **Forgot Password** page ended with a `Row` which held "Remember your
  password?" and the "Sign In" button. On a 320-pixel-wide phone that row was
  **209 pixels too wide**, so the words were drawn on top of each other. The
  row is a `Wrap` now, and the page scrolls;
* the **splash** page and the **Forgot Password** page did not scroll, so
  their last words were cut off on a short phone. Both pages scroll now;
* a long **button label** ("Continue with Google") was cut off with an
  ellipsis. The label may use a second line now, and the button grows with
  it.

The rule is kept by `test/auth_screen_layout_test.dart`. The test pumps the
login page, the phone page, the role choice of a **Google** account, the
registration and the forgotten password at 320×568, 360×640 and 412×732 with
the font 1.0, 1.3 and 1.6, and fails when

* a word is drawn on another word (the places of the words are compared), or
* the page reports an overflow (Flutter raises an error for that).

```bash
flutter test test/auth_screen_layout_test.dart
```

### 7.5 The Google page shows "myfirstapp-fa30f52b.firebaseapp.com"

After "Continue with Google" the page of Google says *"Sign in to continue
to …"*. The name behind that text is the **address of the sign-in** — the
`authDomain` of the app (`lib/firebase/firebase_config.dart`). The project
was created with the name `myfirstapp-fa30f52b`, so that is what a user
sees.

Two ways to change it:

1. **The own address of StayServe** (the better one): as soon as
   `stayserve.co.in` points to Firebase (see the records in the
   prerequisites), put `authDomain: 'stayserve.co.in'` into the `android`,
   `ios` and `web` options of `lib/firebase/firebase_config.dart`. The page
   of Google then says "Sign in to continue to stayserve.co.in". The address
   has to be an **authorized domain** of the project (Authentication →
   Settings → Authorized domains).
2. **The name of the OAuth client**: in the Google Cloud console
   (APIs & Services → Credentials) the Android client of the project can be
   renamed to "StayServe". The API of the OAuth clients (`oauth2.googleapis.com`)
   is not switched on for this project, so the rename is a task of the owner
   in the console.

### 7.6 The iOS build fails with "Exited with status code 255"

The Xcode build of the app fails with

```
Uncategorized (Xcode): Exited with status code 255
```

and the real reason is only visible in the log of the tool:

```
resource fork, Finder information, or similar detritus not allowed
```

The cause is **iCloud Drive**, not the project. The project lies in
`~/Desktop`, and the Desktop is synchronised. The file provider of iCloud
marks every **folder** it creates inside the synchronised area with the
attribute `com.apple.FinderInfo`. The Flutter framework is a **bundle** — it
has an `Info.plist` — and `codesign` refuses a bundle whose folder carries
the Finder information. The tool removes the attribute of the binary, but not
of the folder around it.

The fix is to build **outside** the synchronised area:

```bash
bash tools/prepare_build_dir.sh           # the build folder becomes a link
bash tools/prepare_build_dir.sh --check   # only report the state
```

The script replaces the `build` folder with a link to
`~/Library/Application Support/StayServe/build` (or to the folder of
`STAYSERVE_BUILD_DIR`). Everything keeps working: `flutter build`,
`flutter drive` and the scripts of the project all use the path `build`,
and the link leads them to the real folder.

Removing the attribute by hand (`xattr -cr build`) does not help — the file
provider adds it again within a few seconds.

**`flutter clean` removes the link.** It deletes the link itself and leaves
the folder it points to alone, so the next build writes into a real
`build` folder inside the synchronised Desktop — and the iOS build fails
again with the same message. Run the script **after** every
`flutter clean`:

```bash
flutter clean
bash tools/prepare_build_dir.sh
flutter build ios --release --no-codesign
```

---

### 7.7 The production check prints an **empty** database

The check of the production data

```bash
node tools/production_state.mjs
```

prints `0 document(s)` for **every** collection — and the app seems to have
lost every user, every room and every message. Nothing is lost.

The cause is an **expired access token**. The token of the Firebase CLI is
only valid for an hour; afterwards the API answers with `401`, and the
script used to print the empty answer of the API as if it were the content
of the database. A deleted database and an expired token looked exactly the
same.

The tools refresh the token now — with the helper
`tools/firebase_cli_token.mjs`, which every tool of the project uses:

```bash
node --test tools/firebase_cli_token_test.mjs   # the tests of the helper
```

The check also **fails loudly** now: a request which the API refuses ends
the script with an error instead of a list of zeroes. When the refresh
itself fails, the error names the way out:

```bash
firebase login --reauth
```

### 7.8 The Android build prints the KGP warning

```text
WARNING: Your app uses the following plugins that apply Kotlin Gradle Plugin (KGP): …
```

The warning names the Flutter plugins which apply the **Kotlin Gradle
Plugin** in their own `android/build.gradle`. The plugin decides that, not
StayServe — a newer release of the plugin is the only real fix.

The FlutterFire packages of this project use **AGP's built-in Kotlin** since
the releases of 2026-11-16 and do not apply the legacy plugin any more
(see section 6.5). Two things are worth knowing when the warning comes
back:

* The plugin has to be upgraded — and the FlutterFire packages have to be
  upgraded **together**, because the Apple packages of the set have to ask
  for the same Swift package of the Firebase Apple SDK.
* A plugin which applies the Kotlin Gradle Plugin itself cannot be removed
  from the project as long as it is needed — but it has to be replaced by a
  release which uses the built-in Kotlin, because Flutter removes the
  temporary support for the legacy plugin.

The build of this project is **quiet** about the Kotlin Gradle Plugin: the
app and all twenty of its Android plugins use the built-in Kotlin of AGP, so
neither the warning above nor

```text
w: Deprecated 'org.jetbrains.kotlin.android' plugin usage
```

is printed. `test/flutterfire_release_train_test.dart` checks that.

### 7.9 The CI prints a deprecation warning about Node.js 20

```text
! Node.js 20 is deprecated. The following actions target Node.js 20 but are
being forced to run on Node.js 24: actions/checkout@…, actions/setup-java@…,
actions/setup-node@…
! setup-java v4 is deprecated and will no longer receive updates. Please
migrate to actions/setup-java@v5.
```

The runners of GitHub Actions do not support the **Node.js 20** runtime any
more — the actions which target it are forced to Node.js 24, and the
releases of `actions/setup-java` v1 to v4 are deprecated outright.

The workflow `.github/workflows/ci.yml` therefore uses the releases which
run on Node.js 24:

| Action | Release | Why |
|---|---|---|
| `actions/checkout` | v7 | Node.js 24 runtime; the v7 release also refuses to check out the code of a fork pull request for the triggers `pull_request_target` and `workflow_run` — the workflow of this project uses neither |
| `actions/setup-node` | v7 | Node.js 24 runtime |
| `actions/setup-java` | v6 | Node.js 24 runtime; the README of the action names v6 as the release to upgrade to |
| `subosito/flutter-action` | v2 | the newest release |

Every action is pinned to the **commit** of its release, not to the tag: a
tag can be moved, a commit cannot. `test/ci_workflow_pins_test.dart` keeps
both of these true — the pins are commits and no action of the workflow is
older than the first release on Node.js 24.

### 7.10 The build prints a notice about the Java source level 8

```text
warning: [options] source value 8 is obsolete and will be removed in a future release
Java compiler version 21 has deprecated support for compiling with source/target version 8
```

A few Flutter plugins still compile their Java sources with `source` and
`target` 8. The app itself and every plugin of the FlutterFire train
compile with Java 17, so the notice is about the sources of the plugins —
and those are not part of this repository.

The flag which AGP itself names silences it:

```properties
android.javaCompile.suppressSourceTargetDeprecationWarning=true
```

It lives in `android/gradle.properties`. `test/android_build_warnings_test.dart`
keeps the build of the Android app free of this notice, of the warning about
the Kotlin Gradle Plugin and of the opt-out of the Kotlin support of AGP.

### 7.11 The Xcode build shows hundreds of issues

After a `flutter build ios` the build of the app shows hundreds of
warnings — the issue navigator of Xcode listed **345** of them. The build
is green — every one of them is a warning — and they come from two
different places:

| What | How many | Where |
|---|---|---|
| `Stale file '…' is located outside of the allowed root paths` | 409 | the build database of Xcode |
| the deprecation warnings of three Firebase plugins | 22 | the sources of the plugins (11 places, each compiled for two architectures) |

The build log prints 431 warning lines for them — the navigator groups
the warnings of the same kind into one issue. A build which relinks
everything shows two more kinds: 10 warnings of the linker
about the binary of the Firebase App Check (`address=0x5FCE3 points before
section(30) start`) and the notice `Metadata extraction skipped, no
AppIntents.framework dependency found`. Both are harmless.

#### The stale files

`flutter build ios` writes its products into `build/ios` — the Flutter
tool passes `BUILD_DIR=<project>/build/ios` to `xcodebuild` — and leaves
them in the build database of Xcode:

```
~/Library/Developer/Xcode/DerivedData/Runner-…/Build/Intermediates.noindex/XCBuildData/build.db
```

A build which uses the **default build location** of Xcode
(`xcodebuild`, and with it the job `ios` of the CI) looks for those
files in its own output folders (`…/DerivedData/Runner-…/Build/Products`,
`…/Build/Intermediates.noindex` and `/tmp/<Package>.dst`), finds them
outside of them and reports every one of them as a stale file. The files
are harmless — they are the products of the last command line build — and
the **second** build does not report them any more, because the first
build has removed them.

The order of the two builds is what matters:

| The last build | The next build with the default build location |
|---|---|
| `flutter build ios` | 409 stale-file warnings |
| a build with the default build location | no stale-file warnings |

The build in the Xcode IDE writes its products into `build/ios` as well,
so it does not report them. The warnings are in the log of the command
line builds — in the log of the job `ios` of the CI and in the terminal
of `flutter build ios`.

#### The warnings of the plugins

The 22 warnings are deprecations inside `firebase_auth` 7.1.0,
`cloud_firestore` 7.2.0 and `cloud_functions` 7.1.0 — all three are
already on their newest release on pub.dev, so they cannot be fixed in
this repository:

| The file of the plugin | The place | The warning |
|---|---|---|
| `FLTFirebaseAuthPlugin.swift` | 77, 78 | `use '#selector' instead of explicitly constructing a 'Selector'` |
| `FLTFirebaseAuthPlugin.swift` | 459 | `unnecessary check for 'iOS'` |
| `FLTFirebaseAuthPlugin.swift` | 468 | `'keyWindow' was deprecated in iOS 13.0` |
| `FLTFirebaseAuthPlugin.swift` | 1030 | `'fetchSignInMethods(forEmail:completion:)' is deprecated` |
| `FLTFirebaseAuthPlugin+User.swift` | 243 | `'updateEmail(to:completion:)' is deprecated` |
| `FLTFirebaseFirestorePlugin.swift` | 348 | `'setIndexConfiguration(_:completion:)' is deprecated` |
| `FirebaseFirestoreWriter.swift` | 52, 56 | `expression implicitly coerced from '[String : Any]?' to 'Any'` |
| `FirebaseFirestoreWriter.swift` | 210 | `left side of nil coalescing operator '??' has non-optional type` |
| `FirebaseFunctionsPlugin.swift` | 25 | `expression implicitly coerced from '[String : Any?]' to '[String : Any]'` |

They do not fail the build, and the CI does not show them.

#### The fix: one file for every build

Xcode can read one file of build settings for **every** build and apply it
to **all** targets — including the Swift packages of the Flutter plugins.
The file `ios/Flutter/XcodeWarnings.xcconfig` holds it:

```properties
DISABLE_STALE_FILE_REMOVAL = YES
OTHER_SWIFT_FLAGS = $(inherited) -suppress-warnings
OTHER_CFLAGS = $(inherited) -Wno-deprecated-declarations
```

Only this scope reaches the plugins. A setting in the project
(`project.pbxproj`) or in the workspace (`WorkspaceSettings.xcsettings`)
is **ignored** by them, because they are built as Swift packages and not
as targets of the project. That was measured: a setting in the project
lowered the number of the stale-file warnings from 409 to 337 (the 72
warnings of the app target disappeared, the ones of the packages stayed),
a setting in the workspace changed nothing, and only the global scope
removed all of them.

The file is registered with

```bash
bash tools/enable_quiet_xcode_builds.sh
```

The script writes the user default `OverridingXCConfigPath` of Xcode and
sets the environment variable `XCODE_XCCONFIG_FILE` of the session.
Apple documents the environment variable in the manual of `xcodebuild`:
*"Set to a path to a file, build settings in that file will be loaded and
used when building all targets. These settings will override all other
settings."* The script also sets the user default, so the setting
survives a restart of the machine.

> **Quit Xcode and open it again after switching the setting on.** Its
> build service reads the setting when it starts.

After that the build has no stale file and no warning of the plugins any
more — also after a `flutter build ios`. The setting can be undone:

```bash
bash tools/enable_quiet_xcode_builds.sh --disable
```

#### What the settings cost

| The setting | What it does | What it costs |
|---|---|---|
| `DISABLE_STALE_FILE_REMOVAL = YES` | Xcode does not report (and does not delete) the files of the last command line build | the DerivedData folder keeps the files of older builds; `xcodebuild clean` or the deletion of the folder removes them |
| `OTHER_SWIFT_FLAGS = $(inherited) -suppress-warnings` | the warnings of the Swift code are hidden | also the warnings of the own code of the app — the app has almost no native code (`AppDelegate.swift`) |
| `OTHER_CFLAGS = $(inherited) -Wno-deprecated-declarations` | the deprecation warnings of the Objective-C code are hidden | the same |

#### The workaround without any setting

Build in Xcode twice. The first build removes the files of the last
`flutter build ios`, the second one has nothing to report.

---

## 8. Promoting a user to admin

The app can **never** hand out the first admin role on its own:

| Where | What it allows |
|---|---|
| `registerUserRole` (sign-up) | only `student` and `owner` — a user can never claim `admin` for themselves |
| `setUserRole` (callable) | only an account that is *already* an admin may call it |
| `firestore.rules` | **no** client may write the `role` field of a profile — the role is server-owned |

So the first admin has to be granted **out of band**. `tools/make_admin.mjs`
does that:

```bash
cd ~/Desktop/StayServe

# list every account with its current role
node tools/make_admin.mjs --list

# promote somebody to admin
node tools/make_admin.mjs --email you@example.com

# promote somebody to admin by uid
node tools/make_admin.mjs --uid vALy1rgiCGPWNOrKqyPKBOyctQz2

# take the admin role away again
node tools/make_admin.mjs --email you@example.com --role student
```

The script writes **both** halves of the role:

1. the custom claim `{"role":"admin","admin":true}` in Firebase Auth, and
2. `users/{uid}.role = "admin"` in Cloud Firestore.

Both are needed: the **claim** decides what the Firestore rules allow, the
**profile field** decides what the app shows. The script also creates the
profile document if the user does not have one yet.

**Authentication:** the script reuses the OAuth token of the Firebase CLI, so
the machine only needs `firebase login` — no service-account key:

```bash
npm i -g firebase-tools
firebase login
```

The CLI token expires after about an hour; the script refreshes it
automatically by running a harmless `firebase projects:list` first.

> **After promoting somebody, that user has to sign out and sign in again.**
> The ID token that is already in the app still carries the old claims. The
> app refreshes the token (`getIdToken(true)`) on every session start, so a
> fresh sign-in always picks up the new role.
>
> The Identity Toolkit REST API does not expose a "revoke the refresh tokens"
> method (that only exists in the Admin SDK, which would need a
> service-account key), so the script cannot force it — sign out and in again.
>
> **Only promote an account whose password you control.** An admin can approve
> bookings, verify payments and read every profile in the project.

Check the result with:

```bash
node tools/make_admin.mjs --list
```

The current admin of this project is **`shauryapratapraiom@gmail.com`**
(uid `vALy1rgiCGPWNOrKqyPKBOyctQz2`).

---

## 9. Remaining known issues

1. **Phone (SMS) verification is switched off** (`REQUIRE_PHONE_OTP=false`).
   The email address is the only verified identity, and the phone number is
   optional contact information. This is deliberate: SMS costs roughly
   INR 0.25–7 per message and the feature is not paid for yet. Turning it
   back on is documented in section 3.3.
2. **Browser App Check is registered but not enforced.** The Web Firebase app
   has the reCAPTCHA Enterprise provider
   (`6LdABDUuAAAAALANiAAsOKmI8DwqXO0G-LHu-4sB`) and the release build
   activates it, but no service is in enforcement mode and the shared
   callable-enforcement switch remains `false` until every supported client
   has a valid token. The Android release build uses Play Integrity, which
   only returns a token for an app which is installed from Google Play, so
   the switch must not be turned on before the Play rollout.
3. **The UPI VPA is duplicated in two places** — the `PLATFORM_UPI_VPA`
   environment variable of the Cloud Function and
   `AppConstants.platformUpiVpa` in the app. The client asserts that both
   match, so a mismatch fails loudly instead of redirecting money, but the
   value still has to be updated in both places.
4. **UPI payment confirmation is admin-mediated.** The app records the
   transaction reference the user typed in and an admin confirms it; there is
   no payment-gateway webhook to confirm the money actually arrived
   automatically. A gateway webhook (e.g. Razorpay/Cashfree) would remove
   the manual step.
5. **OTP delivery is not end-to-end encrypted** — the code is hashed at rest
   in Firestore, but it travels over the provider's own channel (email/SMS).
   Consider adding a second factor for admin accounts.
6. **The root dev dependency still carries 13 moderate `npm audit`
   advisories.** They all come through `firebase-tools` and affect the local
   CLI/emulator toolchain, not the deployed Functions. The Functions runtime
   itself has **0** production advisories. The audit's suggested fix is an
   unsafe downgrade of `firebase-tools`, so it is intentionally not applied.
   The advisories of the **high** and **critical** level are fixed: the
   patched transitive packages (`cross-spawn`, `ws`, `tar`, `websocket-driver`)
   are pinned with `overrides` in `package.json` and
   `functions/package.json`, so the audit of the CI is green. `tar` is pinned
   to 8.x because every 7.x release is inside the vulnerable range and
   `firebase-tools` still asks for `^7.5.21`; the API which `firebase-tools`
   uses (`tar.create`) is unchanged in 8.x.
7. **Some end-to-end paths still depend on external services.** The local
   suite contains 684 Dart/widget tests (2026-12-22), 1003 backend callable
   state-machine/security checks, 170 Firestore-rules assertions and 30
   Storage-rules assertions. The private-location operator CLI has its own
   regression suite. Against production, the deployed-rules check reports 46
   passing assertions and the isolated core-flow smoke test reports 25; both
   remove their disposable artifacts before exiting. The OTP sign-up flow is
   additionally covered end to end by `tools/signup_e2e.mjs` (real mail → code
   → verify → profile written).
8. **The custom claims are attached asynchronously.** `completeRegistration`
   and the revision-aware role-claim jobs publish the `role` / `admin` claims
   after the authoritative Firestore profile changes, so the token issued at
   sign-up may not carry them immediately. The app refreshes the token after
   registration, on session start and after a role change, but a third-party
   client that talks to the project directly would have to do the same.
9. **Old clients need a minimum-version or force-update transition.** The
    production location rollout is finalized: exact addresses live only in
    `roomPrivate/{roomId}`, public listings retain city/state and the rounded
    `geoCell`, and the durable privacy latch prevents the legacy exact-write
    window from reopening. An old client can therefore no longer save an exact
    public location or create a conversation directly. Distribution should
    require a current client version before old builds are retired.
10. **The warning about Firebase Dynamic Links does not apply to this
    project.** Firebase shut the Dynamic Links service down on 25 August 2025
    and warns about the email-link sign-in of a mobile app, the OAuth flow of
    an Android app with an old Authentication SDK and the OAuth support of a
    Cordova web app. StayServe uses none of them: the sign-in is an email and
    a **password**, the mail with a code comes from the own Cloud Functions,
    the Android app pins the Authentication SDK 23.1.0 (which uses
    `startActivityForSignInWithProvider`), the app has no Cordova part and
    no account of the project ever signed in with an email link. The
    password-reset link is the hosted action handler of the project and
    answers with HTTP 200. `node tools/check_dynamic_links.mjs` proves all
    of this and `test/dynamic_links_test.dart` keeps it true — the details
    are in section 4.3.
11. **A live mailbox bearer token was committed in `.mail_inbox.json`.** The
    file has been deleted and is git-ignored, but the token is still valid at
    the mail provider: **rotate/revoke it there.** Anyone who read the old
    repository can read the OTP inbox until it is revoked.
12. **The stricter rules and legacy backfills are live.** All five production
    profiles are active and registration-complete. The two pre-existing
    listings received the server-owned `status` / `currentOccupancy` values,
    and both now have exactly one matching private location. A newly created
    legacy-shaped profile would still need the documented backfill or the
    temporary legacy window, but there is no remaining production profile in
    that state.
13. **The new Firestore rules and the Cloud Functions are deployed.** The
    deployed Firestore and Storage rules match the tested local files, every
    function is `ACTIVE` on Node.js 22, and the complete private-location
    verification reports `publicExactRemaining = 0`. The `onRoomCreated`
    trigger must remain deployed: it assigns the server-owned listing
    defaults and the immutable listing generation.
14. **The code of the Firebase Auth phone provider carries the technical name
    of the project.** The template of Google is read only, so a sideloaded
    build receives `… your verification code for myfirstapp-fa30f52b`. The
    build which is installed from Google Play receives the name of the Play
    listing, and the backend sends `<code> is your StayServe login OTP.` as
    soon as a sender is configured. The three ways out are listed in
    §4.1 ("The wording of the phone code").
15. **The iOS build needs an Apple account.** The repository is ready
    (bundle id, icons without an alpha channel, the name under the icon, the
    permissions, the push entitlement, the Google callback scheme, the export
    declaration, the deployment target iOS 15.0) and the CI builds the
    unsigned release of the app on every push. What is missing can only be
    done with an Apple Developer account: the membership, the **Team** in
    Xcode, the APNs key for the push notifications and the record in App
    Store Connect. The details are in section 6.2.
16. **The page of Google after "Continue with Google" names the web address
    of the project.** It says "Sign in to continue to
    myfirstapp-fa30f52b.firebaseapp.com", because that is the `authDomain`
    of the app. The page belongs to Google, but the name behind the text is
    ours: it becomes `stayserve.co.in` as soon as the own address points to
    Firebase and `lib/firebase/firebase_config.dart` uses it. §7.5 ("The
    Google page shows …") lists the two ways and what they need.
17. **The DNS records of the custom domain are missing.** The domains
    `stayserve.co.in` and `www.stayserve.co.in` are attached to Firebase
    Hosting, but the registrar still serves the old records, so the names do
    not reach Firebase (`dnsStatus: DNS_MISSING`,
    `ownershipState: OWNERSHIP_MISSING`). The owner has to add these two
    records at the registrar:

    | Type | Name | Value |
    |---|---|---|
    | A | `stayserve.co.in` | `199.36.158.100` |
    | TXT | `stayserve.co.in` | `hosting-site=myfirstapp-fa30f52b` |

    The TXT record proves the ownership of the domain to Firebase. Without
    it the certificate for the domain is not issued and the address stays
    `HOST_UNHOSTED`. Both names are then served by the same Hosting site,
    and `lib/firebase/firebase_config.dart` has to use the own address as
    the `authDomain` instead of `myfirstapp-fa30f52b.firebaseapp.com`.
18. **No Apple Development Team is selected in the Xcode project.** The
    project has `CODE_SIGN_STYLE = Automatic`, but no `DEVELOPMENT_TEAM`,
    so a local release build stops with *"Building a deployable iOS app
    requires a selected Development Team"*. The CI is **not** affected — it
    builds with `--no-codesign`, and the simulator build needs no team
    either. The team can only be chosen with an Apple account; see §6.2.
19. **The two Cloud App Hosting backends are gone.** The backends
    `stayserve` (asia-southeast1) and `myfirstapp-us` (us-central1) were
    created by accident for this repository, had no `apphosting.yaml` and
    no entry point, and every rollout to them failed. Their automatic
    rollouts were switched off and both backends were deleted, so no
    *App Hosting - Rollout* check can appear on a push any more. See §2.1.
20. **The plugin deprecation warnings are hidden by the quiet-build
    xcconfig.** `firebase_auth`, `cloud_firestore` and `cloud_functions`
    (on their pinned release train) still contain 22 deprecated-API
    warnings that cannot be fixed in this repository. They do not fail the
    build, and `ios/Flutter/XcodeWarnings.xcconfig` — registered globally
    by `tools/enable_quiet_xcode_builds.sh` (Xcode has to be restarted
    once) — keeps them out of the build log. The details are in §7.11.

---

## 10. Demo rooms

The app was reported to show random demo rooms after login. Both possible
sources were checked and are clean:

* **Firestore** — the `rooms` collection holds only the **real** listings of
  the real users (verified through the Firestore REST API with a throw-away
  account that was deleted afterwards), and every other candidate collection
  name is denied by the catch-all rule.
* **The code** — there is no mock/demo room data anywhere under `lib/`. The
  hardcoded mock lists were removed in the first repair round.

If demo rooms are still visible, the running app is an **old build** — install
the freshly built APK (`build/app/outputs/flutter-apk/app-debug.apk`). The
rooms that were shown came from the old hardcoded lists, not from the
database.

> The listings that are really in the database are visible in the student
> search. A listing that was written without the server-owned `status` was
> invisible there — the backfill (`tools/backfill_rooms.mjs`) has repaired the
> two existing listings, and `tools/verify_room_visibility.mjs` proves the
> whole path end to end against the deployed project.

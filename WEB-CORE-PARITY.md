# TAM Web: three Android workflows

This is a staging candidate based on the web release that already includes the
login, representative, archives, and missing-account activation fixes. Do not
replace that release until staging is complete.

- **Subscriptions:** after a successful local save, open the individual receipt
  immediately. Search existing receipts in the selected dues year by member
  name, financial guide, card, or payment reference. PDF can be downloaded in
  the browser. A cloud-enabled client labels a payment awaiting sync provisional.
- **Reports:** open the payment journal from Reports or Subscriptions. Filter by
  receipt date, method, and district. Includes PDF and CSV; subscription, card
  and total amounts are separate. Recorded cash dates are independent of the
  dues year; undated entries are identified as such.
- **Members:** edit actual enrollment from the list or the member's details.
  The browser stores the date, computes dues starting in the following month
  for late enrollments, and queues a date-only cloud update. Unspecified dates
  still start at January 2026. Payment history before 2026 remains visible,
  without offsetting the post-2025 dues.

## Staging before rollout

Use a separate Supabase project and synthetic identities. Verify that
`members.joined_on` is defined (migration 005, only if needed in staging), that
date updates are acknowledged by the server and visible from a fresh browser
and Android 1.4.9, and that staff/member scopes and existing sign-in and
activation behavior are preserved. Exercise pending payment sync, reload and
PDF download. In production do not change existing rows or apply SQL as part
of this branch review. This does not include the separate 1.5.0 executive-dues,
receipt snapshots or inter-office transfer features.

## Web release safety

This branch removes browser-side default credentials and phone-derived account
provisioning. Web login uses Supabase Auth; an existing session can only use
its matching cached cloud profile. Adding a member stores contact information,
but only the already-deployed administrator activation workflow creates the
login. No server function is deployed and no passwords are reset by the web
release. The unused legacy provisioning function source is removed from this
web repository; any separately deployed legacy function or Android client is
outside this web release.

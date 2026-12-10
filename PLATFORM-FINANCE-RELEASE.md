# TAM Mobile 1.5.0 — financial update candidate

## Staging checklist (not a production runbook)
1. Use a separate environment and synthetic fixtures. Apply SQL migrations 007–012 in order after 001–006.
2. Review the dues and rates in each existing device against the agreed register. Publish a single agreed policy only after review; the migrations deliberately do not assume a production rate or copy private data. Online views can use the cloud inputs; offline reports still use the device's local inputs. Do not advertise unconditional offline parity.
3. Compare an administrator, member, and representative on the same scope and date. Cover January 2026, late enrollment, 2027 payments allocated to 2026, and the exclusion of pre-2026 archive. Executive-office membership must be assigned explicitly per member and year after reviewing the roster. The approved annual 2400 MRU replaces monthly dues and is charged in full at the first eligible month; never infer office membership from login permissions. Activate the common ledger policy before assigning dues.
4. Confirm a receipt only after sync. Offline unconfirmed previews say so. Do not manufacture historical receipt snapshots. Test a duplicate request, later payment, cancellation, and concurrent editing.
5. Record a synthetic transfer and confirm it from a second staff account. Distinguish share, actual confirmed transfer, outstanding transfer, direct member payment, and executive expense. Evidence is a reference, not a file upload. Annual approval records an immutable office-ledger snapshot, not a member debt lock.
6. Restore an encrypted backup on a disposable device with no pending financial writes. Wrong passphrase and tampering must leave current data unchanged. Check Arabic XLSX in Excel and on Android. Verify the APK signature matches the previous Android package. No iOS build.

## Rollout
Do not run SQL against the live project until the staging checks are complete, a verified backup exists, and the operator has authorized the production migration. Keep 1.4.9 available for existing users during verification; test concurrent legacy-client operations before requiring all offices to upgrade.

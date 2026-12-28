# Google Workspace for custom builds

Matry builds without a Google account. This source ZIP does not include a configured Google client, developer secrets or Google account data. Use your own Google project for a customized build. Do not impersonate the publisher or reuse their domain. Change the bundle ID and signing configuration if distributing your own version.

## Connecting an account

1. Open **Matry → Settings → Connectors**.
2. Choose **Connect** beside Gmail, Calendar, Meet, Drive or Docs. Turn on just the features they want, then choose **Connect with Google**. The account-level button alone requests identity only.
3. Select an account in the normal browser and approve Google's permission screen. Matry returns to the foreground and displays the verified email and available features.
4. Type a request in the menu bar or start a new Live Call. For example, “Read my last five unread emails” or “Schedule a Google Meet tomorrow at 4 PM.” Fill in any missing addresses. Review the details and click the final button in Matry to authorize a change.

The public release must work without asking customers for a Google Cloud project, developer key or client ID. **Disconnect locally** disables the chosen service on this Mac. **Disconnect → Revoke Google access and disconnect** applies to Matry’s Google authorization for the account. Switching replaces the local session. It does not revoke the previous account. Revoke first if you want to withdraw that grant as well. If revocation is unconfirmed, remove Matry from [Google Account connections](https://myaccount.google.com/connections). Old experimental sign-ins have a separate removal button.

## Configuring your build

1. In [Google Cloud Console](https://console.cloud.google.com/), create a dedicated Matry project under your organization. Use a different project for tests. Keep the public product under an account you control.
2. In [API Library](https://console.cloud.google.com/apis/library), enable Gmail API, Google Calendar API, Google Meet REST API, Google Drive API and Google Docs API.
3. In [Google Auth Platform](https://console.cloud.google.com/auth/overview), configure **Branding** with the product name, logo, monitored support and developer email addresses, verified domain, public homepage, privacy policy and terms. Describe data use, processing, retention, disconnection and deletion accurately. Set **Audience** to External. Stay in testing and add authorized test users first.
4. In **Data Access**, declare the scopes for the features you will release. Under **Clients → Create client**, select **iOS** and enter **`ai.freefall.app`** as the bundle ID. Google uses this type for macOS too. Leave the existing Desktop registration intact. Copy only the new public client ID ending in `.apps.googleusercontent.com`. See [Google’s Apple setup](https://developers.google.com/identity/sign-in/ios/start-integrating).
5. From the repository root, set the following variable to the new identifier. The build registers the reversed client ID as the callback scheme. This command replaces the standard local app build.

```sh
export MATRY_GOOGLE_MAC_CLIENT_ID='REPLACE_WITH_IOS_CLIENT_ID'
app/scripts/bundle.sh
```

6. On a clean test Mac with no developer credentials, test account selection, denial, Calendar read access, relaunch, refresh after access token expiry and disconnect. Confirm that a different account never sees the first account’s data. Stop if Google requires a client secret. Never distribute a developer secret or ask a customer to configure one.
7. Complete Google's verification process before public launch. Plan for a demonstration video, test instructions, scope-by-scope justification, ownership checks and a review of compliance with the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy). Gmail reading and draft management require restricted-scope review. Sending alone is sensitive. Storing or transmitting restricted data on servers can trigger a security assessment. Review all cloud speech, AI, screen sharing, diagnostics and analytics paths before making privacy claims. [Gmail scope classifications](https://developers.google.com/workspace/gmail/api/auth/scopes)

## Packaging for customers

Use an Apple silicon build machine. Install a Developer ID Application certificate with its private key in Keychain and configure a notarytool profile there. See [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Keep credentials out of source, build logs and chat.

After completing the release checklist, set `FREEFALL_SIGN_ID` to the full Developer ID Application identity and `FREEFALL_NOTARY_PROFILE` to the Keychain profile name. Set `MATRY_GOOGLE_MAC_CLIENT_ID` to the approved public Apple client ID. Set `MATRY_GOOGLE_VERIFIED_CLIENT_ID` to the same value **only after** Google approval and clean-Mac testing. This is a human attestation. The script cannot query Google for approval or detect the registration type from the identifier.

With permission to submit the app and disk image to Apple, run `scripts/build_dmg.sh --public`. This replaces the output DMG, submits to Apple, staples, checks Gatekeeper and tests the mounted image. Verify the exit status and test the exact signed artifact on a clean Mac before distribution. A DMG can exist after a failed check.

## Consent and capabilities

Except for identity, scope names below follow `https://www.googleapis.com/auth/`. A change requests a fresh grant for the whole selection. The account subject comes from Google's userinfo endpoint. Matry checks both the returned scopes and the locally enabled features. One account can be active at a time.

| Feature | Scope suffix | Purpose |
| --- | --- | --- |
| Account | `openid email` | Stable subject and verified account display |
| Gmail inbox | `gmail.readonly` | Search, recent and unread mail, threads, local excerpts |
| Gmail send | `gmail.send` | Send a reviewed message |
| Gmail drafts | `gmail.compose` | Save a reviewed draft. Google also allows sending under this scope. Matry separately gates sending. |
| Calendar view | `calendar.events.owned.readonly` | Read owned events and check a time range |
| Calendar changes and scheduled Meet | `calendar.events.owned` | Create and manage owned events, request conference data |
| Calendar selection | `calendar.calendarlist.readonly` | List calendars, filtered to owners |
| Instant Meet | `meetings.space.created` | Create a standalone space |
| Drive and Docs | `drive.file` | Access app-authorized files only. Google combines per-file read and write. Local switches restrict each operation. |

Google documents [Calendar permissions](https://developers.google.com/workspace/calendar/api/auth), [asynchronous Meet creation](https://developers.google.com/workspace/calendar/api/guides/create-events), [instant Meet spaces](https://developers.google.com/workspace/meet/api/reference/rest/v2/spaces/create) and [per-file access](https://developers.google.com/workspace/drive/api/guides/api-specific-auth). Matry omits redundant read and send scopes when the chosen higher scope covers them.

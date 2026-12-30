# 0004. Consent before data goes to the AI provider

- Status: Accepted (Phase 7.2)
- Date: 2026-12-16

## Context

Two optional features send data to a third party (Anthropic, through the Claude Messages API, with the user's own
key): the layout assistant sends the floor plan geometry, the furniture list, the layout and the typed text; "add
product by link" sends a link or an article number. App Store Review Guideline 5.1.2(i) asks for a clear disclosure
and explicit permission before data is shared with third-party AI, 5.1.1(ii) for an easy way to withdraw it, and
5.1.1(i) for a privacy policy link inside the app. See `docs/research/app-store-requirements-2026-12.md`.

The app has several entry points to the API (propose, the correction rounds of the fix loop, critique, link import)
and will get more. A check repeated in views or view models would be forgotten in the next one.

## Decision

1. **One answer, modelled as a value.** `AIDataSharingConsent` is `notAsked`, `granted(version:date:)` or
   `declined`. A grant counts only for `AIDataSharingConsent.currentTextVersion`; raising the constant (because the
   text in `AIDataSharingDisclosure` changed in meaning) makes the app ask again. One consent covers both features,
   so the window always describes both.
2. **Stored beside the settings, not in them.** `SettingsStore` gets `loadAIDataSharingConsent()` and
   `saveAIDataSharingConsent(_:)` (one `UserDefaults` key, JSON). The consent is not a field of `AppSettings` and
   the two calls have no default implementation: `save(_:)` cannot change the consent, so a stale settings copy can
   neither grant nor withdraw it. Reading is fail-closed: an unreadable value is `notAsked`.
3. **One choke point: `ClaudeClient`.** `ClaudeClient.send` is the only code that reaches the HTTP transport. It
   calls `AIConsentGate.requireConsent()` before every request (retries and later rounds included), before the
   Keychain is read. Without a granted consent it throws `ClaudeError.consentRequired` and nothing is sent. The
   client already holds the `SettingsStore`, so no initialiser changed.
4. **The view models ask the same gate first.** `LayoutAssistantViewModel` and `IKEAImportViewModel` adopt
   `AIConsentRequesting`: an action started without consent only sets `isAwaitingAIConsent`; "Allow" stores the
   consent and carries on with that action; "Not now" stores `declined` and drops it. The window appears again only
   when the user starts an AI action again. The app shows one consent window for any `AIConsentRequesting`.
5. **Withdrawal** is a row on the AI page of Settings. It writes `declined`; the next request is refused by the
   gate. A request already on the wire may finish; the fix loop ends with the best proposal so far
   (`Termination.interrupted(.consentRequired)`).
6. **Texts live in the package** (`AIDataSharingDisclosure`, `PrivacyNotes`), next to the version constant, so
   tests can check that the window names the provider and lists everything that is sent.
7. **Privacy policy link.** `AppLinks.privacyPolicyURL` reads the Info.plist key `SCANSPACE_PRIVACY_POLICY_URL`
   (build setting of the same name). Only an `https` URL with a host counts; the reserved example domains, the
   placeholder default, do not. Without a usable link the app shows `PrivacyNotes.summary` instead.

## Alternatives considered

- **Decorators around `LayoutAssistantServing` and `IKEAProductImporting`.** Two wrappers to keep in step, and a
  service built without its wrapper would send without asking. Rejected for the single guard in the client.
- **A decorator around `ClaudeHTTPTransport`.** The check would run after the Keychain read, and the client turns
  unknown transport errors into a generic network error, so the typed state would be lost.
- **Checks in the views.** Cannot be tested in the package and are easy to miss in a new screen.
- **A field of `AppSettings`.** Every existing `save(_:)` of a settings copy could then overwrite the consent.
- **A separate consent store protocol.** Cleaner in name, but every client, service and view model initialiser
  would need another parameter; the `SettingsStore` is already everywhere the answer is needed.

## Consequences

- No request can reach the network without consent, whoever calls the client. Tests that go through `ClaudeClient`
  must use a store with a granted consent (`InMemorySettingsStore(aiDataSharingConsent:)`).
- Every `SettingsStore` implementation must store the consent (four exist: two in the package, two test fakes).
- With no API key and no consent the user sees the consent window first and the missing-key message after
  "Allow". Accepted: the view models never see the key, and asking early sends nothing.
- When a request starts to carry another kind of data, `AIDataSharingDisclosure` and `currentTextVersion` must
  change together; nothing enforces that except review.

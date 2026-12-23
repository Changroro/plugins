# Setup

`iosdev setup` covers the first two sections. Everything after them is needed only for TestFlight, and for iPhone installs over SSH. Do only the parts that are missing. Steps marked **user** need a password, a login, or a key, so the user runs them.

## On each Mac

**user** Xcode 27+ from the App Store on an Apple Silicon Mac, and Homebrew. `iosdev setup` then runs the equivalent of:

```bash
brew install node jq xcodegen asc mobai-app/tap/simslim
```

`jq` ships with recent macOS. `xcodegen` is needed only for projects with a `project.yml`, `asc` only for TestFlight.

## On another PC (skip when working on the Mac itself)

`ssh` and `rsync` must be installed, and `ssh <mac> true` must work with a key and no password prompt. Turn on Remote Login on the Mac; Tailscale is an easy way to reach it from anywhere. Then name the SSH hosts once, in any order; this writes `~/.config/iosdev/config`:

```bash
iosdev setup macbook mac-mini
```

## App Store Connect key (TestFlight, and device installs without an Xcode account)

1. **user** Create an API key in App Store Connect > Users and Access > Integrations (App Manager or Admin) and save the `.p8` under `~/.appstoreconnect/private_keys/` on the Mac.
2. **user** On the Mac: `asc auth login --bypass-keychain --name <label> --key-id <KEY_ID> --issuer-id <ISSUER_ID> --private-key <path to .p8>`
3. **user** Add to `~/.zshenv` on the Mac, so SSH sessions see it: `export ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_PRIVATE_KEY_PATH=...`

## Signing over SSH

Sitting at the Mac with an Apple account in Xcode, nothing is needed: Xcode signs automatically.

Over SSH or in the background the login keychain is locked, so signing needs its own keychain. `iosdev` uses it when both files exist: `~/Library/Keychains/build.keychain-db` and its password in `~/.config/asc/build-keychain-pw` (mode 600).

Creating it makes two certificates in the Apple account, which has a limit, so ask the user first and check `asc certificates list` for ones that already exist. Run on the Mac:

```bash
umask 077; mkdir -p ~/.config/asc; cd ~/.config/asc
openssl rand -base64 24 > build-keychain-pw; PW=$(cat build-keychain-pw)
security create-keychain -p "$PW" build.keychain-db
security set-keychain-settings build.keychain-db
for t in DISTRIBUTION DEVELOPMENT; do
  asc certificates create --certificate-type $t --generate-csr --key-out $t.key --csr-out $t.csr --output json \
    | jq -r '.data.attributes.certificateContent' | base64 -D > $t.cer
  security import $t.key -k build.keychain-db -T /usr/bin/codesign -T /usr/bin/security
  security import $t.cer -k build.keychain-db -T /usr/bin/codesign
done
security find-certificate -a -c "Apple Worldwide Developer Relations" -p | security import /dev/stdin -k build.keychain-db
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" build.keychain-db
security find-identity -v -p codesigning build.keychain-db      # must list one Distribution and one Development
```

Both are required: archiving signs with Development, exporting re-signs with Distribution.

## App Store profile for a new app or extension

Each bundle ID needs an App Store profile that contains the Distribution certificate from that keychain:

```bash
asc certificates list --certificate-type DISTRIBUTION --output table
asc bundle-ids list --output table
asc profiles create --name "<App> App Store" --profile-type IOS_APP_STORE --bundle <BUNDLE_RESOURCE_ID> --certificate <CERTIFICATE_ID>
```

The app record itself is created by the user's web login: `asc web auth login`, then `asc web apps create --name ... --bundle-id ... --sku ...`.

## Project requirements for TestFlight

- `CFBundleShortVersionString` is `$(MARKETING_VERSION)` and `CFBundleVersion` is `$(CURRENT_PROJECT_VERSION)`.
- `ITSAppUsesNonExemptEncryption` is in Info.plist (`NO` when the app uses only HTTPS and system encryption).
- `MARKETING_VERSION` has one value across targets.

## When signing fails

- `errSecInternalComponent`, or an archive that waits for a keychain dialog: it is signing with the login keychain. Check that both files above exist on that Mac.
- "ambiguous" certificate: an expired or duplicate certificate of the same name is in another keychain.
- Two Development certificates in a team are normal: one from the Xcode account, one from the API. Do not revoke either without checking every profile with `asc profiles links certificates`.

# Insta9

[Русский](README.ru.md) · [Experimental WARP release](https://github.com/bmarcnhii1-max/Insta9/releases/tag/v0.2.0-warp1)

**WARP preview:** tap Shiro WARP at login or WARP in Settings. Off by default. Consent registers a Cloudflare device directly; its keys stay in Keychain. New API and media requests use in-process streams, with no system VPN or daemon. DNS stays on the system resolver. Existing connections may continue. Media uses a loopback relay and OpenSSL with the bundled roots; redirects and some playback formats are unsupported. Toggle off/on to retry. An isolated iPhone 4S test on iOS 9.3.6 verified registration, handshake, a byte range and the first second of a public MP4. An unauthenticated GET to i.instagram.com/robots.txt over WARP returned HTTP 301. Login and authenticated endpoints were not tested.

Combined work: [GPLv3](LICENSE). Includes [Shiro v1.4.0-stable](https://github.com/sqmrak/shiro/tree/689053667e4f93026dc9f120b8699bc3746023db) core and registration roots by @sqmrak, plus [OpenSSL 3.5.9](https://github.com/openssl/openssl/releases/tag/openssl-3.5.9) (Apache-2.0). Build on Linux with the meow toolchain, curl, Perl and make. The build script downloads and verifies OpenSSL.

An unofficial, native Instagram client for **legacy iPhones, iPads and iPod touch**. Built with Objective-C and UIKit, Insta9 connects directly from your device.

**Built with [meow](https://github.com/sqmrak/meow) by [@sqmrak](https://github.com/sqmrak).**

## What works in the app

- Browse a paginated feed, swipe through albums, search accounts and hashtags, and view activity.
- Watch Stories and Reels, open highlights, and repost to your profile.
- Use Direct with photos, videos and voice messages. Pin conversations locally.
- Switch accounts, edit your profile, manage Close Friends, and browse saved and archived posts.
- Choose light, dark or classic appearance. Data Saver disables video preloading.

## Device compatibility

| Family | Development devices | Other candidates (untested) |
| --- | --- | --- |
| iPhone | 4S · iOS 9.3.6 | 3GS, 4, 5, 5c |
| iPad | mini (1st generation) · iOS 9.3.5 | iPad 2, 3, 4 |
| iPod touch | — | 4th and 5th generations |

This is a **32-bit armv7** build targeting iOS 6–9. The model list is a compatibility guide. Installation, network access and video playback depend on the device and OS. iOS 11 and later cannot run this build.

## Install

1. Download **one** package from [Releases](https://github.com/bmarcnhii1-max/Insta9/releases). Verify its SHA-256 against `SHA256SUMS`.
2. **IPA:** use an installer compatible with your device and signing setup. The IPA is locally signed and has no Apple distribution profile. Stock iOS requires a valid signature and provisioning.
3. **DEB:** on a compatible jailbroken device, open the package in your package manager and install it. Avoid installing both formats together.
4. Launch Insta9 and sign in on the device. No account is bundled.

## Optional: prepare your own session offline

For manual login, paste your own `sessionid` into Insta9 on the device. For first-launch file import, download [session_file.py](https://raw.githubusercontent.com/bmarcnhii1-max/Insta9/main/tools/session_file.py) into a private, non-synced folder. Open a terminal there and run **one** command with Python 3.9+:

```sh
python3 session_file.py                 # hidden prompt
python3 session_file.py my-session.json # existing JSON file
```

On Windows use `py -3` instead of `python3`. Never put a token on the command line. The script checks format locally and writes only `sessionid` and `ds_user_id` to `insta9-session.json`. It cannot create or renew a login, check validity online, or copy files to a device. It discards other settings and refuses to overwrite files.

If you have access to the app's data container, close Insta9 and copy the file to `Documents/insta9-session.json` inside that container. The release has file sharing disabled. Import runs only with no saved accounts. The file grants access to your account: delete the desktop copy after transfer and remove the device copy if import fails. Insta9 deletes it on success.

## Beta limitations and privacy

Insta9 uses an undocumented private API. Instagram may reject a login, require verification, limit requests or restrict an account. Stop retrying if challenged. Use a test account. Older iOS trust stores may reject modern certificates. This release checks server trust through iOS before sending HTTP data over its custom TLS transport.

The release was compiled and checked offline. Live endpoints and the new trust check have not been tested end to end. The profile message shortcut requires an existing one-to-one conversation. Story music selection adds a title only. Calls are unsupported.

Session data is stored in the iOS Keychain after validation. Never share passwords, session files, cookies, authorization headers or private messages in issues. Redact screenshots and logs.

## Build and test

Install [meow](https://github.com/sqmrak/meow) and configure the legacy iOS toolchain with an iOS 9.2 SDK you are entitled to use. Run from the repository root:

```sh
bash tools/build-shiro.sh
python3 -B -m unittest discover -s tests -p '*test*.py'
```

`meow.toml` defines the target. The build creates a DEB under `build/`. The Python suite covers offline logic and source contracts. `tests/build-feed-smoke.sh` builds a separate synthetic fixture executable with the Linux meow toolchain. No Instagram credentials are needed for these checks.

## Credits and licensing

- [meow](https://github.com/sqmrak/meow) by @sqmrak — build tool, GPL-3.0-only. Distributed separately.
- [Brighton](https://github.com/sqmrak/brighton) — legacy iOS emulator used during development.
- [instagrapi](https://github.com/subzeroid/instagrapi) — reference for mobile API behavior.
- [Mbed TLS 2.28.8](https://github.com/Mbed-TLS/mbedtls/tree/v2.28.8) — vendored subset under its [own license](src/mbedtls/LICENSE), distributed here under Apache-2.0. Upstream notices are retained.

Original pre-WARP code: [MIT](LICENSE-MIT). Instagram is a trademark of Meta. This project is independent and is not affiliated with or endorsed by Instagram or Meta.

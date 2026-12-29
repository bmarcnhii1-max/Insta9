# Insta9

[Русский](README.ru.md) · [Download v0.1.0 Beta](https://github.com/bmarcnhii1-max/Insta9/releases/tag/v0.1.0-beta)

An unofficial Instagram client for the iPhone 4S and first-generation iPad mini. Written in Objective-C and UIKit, Insta9 connects directly from the device. No desktop proxy or companion server is needed.

**Built with [meow](https://github.com/sqmrak/meow) by [@sqmrak](https://github.com/sqmrak).**

## What works in the app

- Browse a paginated feed, swipe through albums, search accounts and hashtags, and view activity.
- Watch Stories and Reels, open highlights, and repost to your profile.
- Use Direct with photos, videos and voice messages. Pin conversations locally.
- Switch accounts, edit your profile, manage Close Friends, and browse saved and archived posts.
- Choose light, dark or classic appearance. Data Saver disables video preloading.

## Install

The release targets **armv7**. Development devices run iOS 9.3.5 and 9.3.6. The deployment target is iOS 6.0; full compatibility with every older version has not been tested.

1. Download **one** package from [Releases](https://github.com/bmarcnhii1-max/Insta9/releases). Verify its SHA-256 against `SHA256SUMS`.
2. **IPA:** use an installer compatible with your device and signing setup. The IPA is locally signed and has no Apple distribution profile. Stock iOS requires a valid signature and provisioning.
3. **DEB:** on a compatible jailbroken device, open the package in your package manager and install it. Avoid installing both formats together.
4. Launch Insta9 and sign in on the device. No account is bundled.

## Beta limitations and privacy

Insta9 uses an undocumented private API. Instagram may reject a login, require verification, limit requests or restrict an account. Stop retrying if challenged. Use a test account. Older iOS trust stores may reject modern certificates. This release checks server trust through iOS before sending HTTP data over its custom TLS transport.

The release was compiled and checked offline. Live endpoints and the new trust check have not been tested end to end. The profile message shortcut requires an existing one-to-one conversation. Story music selection adds a title only. Calls are unsupported.

Session data is stored in the iOS Keychain after validation. Never share passwords, session files, cookies, authorization headers or private messages in issues. Redact screenshots and logs.

## Build and test

Install [meow](https://github.com/sqmrak/meow) and configure the legacy iOS toolchain with an iOS 9.2 SDK you are entitled to use. Run from the repository root:

```sh
meow build
python3 -B -m unittest discover -s tests -p '*test*.py'
```

`meow.toml` defines the target. The build creates a DEB under `build/`. The Python suite covers offline logic and source contracts. `tests/build-feed-smoke.sh` builds a separate synthetic fixture executable with the Linux meow toolchain. No Instagram credentials are needed for these checks.

## Credits and licensing

- [meow](https://github.com/sqmrak/meow) by @sqmrak — build tool, GPL-3.0-only. Distributed separately.
- [Brighton](https://github.com/sqmrak/brighton) — legacy iOS emulator used during development.
- [instagrapi](https://github.com/subzeroid/instagrapi) — reference for mobile API behavior.
- [Mbed TLS 2.28.8](https://github.com/Mbed-TLS/mbedtls/tree/v2.28.8) — vendored subset under its [own license](src/mbedtls/LICENSE), distributed here under Apache-2.0. Upstream notices are retained.

Original Insta9 code: [MIT](LICENSE). Instagram is a trademark of Meta. This project is independent and is not affiliated with or endorsed by Instagram or Meta.

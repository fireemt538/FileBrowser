# BlobSlop

Filza-style file browser for iOS built on a userspace sandbox escape.

Escape: VoiceShortcuts XPC `resolveBookmarkData:` + forged bookmark `fpid`
(`fp:/<blob>/com.apple.mobileslideshow.PhotosFileProvider//../../…`) → consume the
returned sandbox extension → R/W on `Media` and `Containers`.
Based on [rooootdev/blobswap](https://github.com/rooootdev/blobswap).
UI model borrowed from FilzaSlop / FilzaJailedDS.

## Build

Push to GitHub, then **Actions → build → Run workflow**. Download the
`BlobSlop-unsigned-ipa` artifact and sign it yourself (ESign, Sideloadly,
AltStore, or a paid cert).

Local build:

```
brew install xcodegen
xcodegen generate
xcodebuild -project BlobSlop.xcodeproj -scheme BlobSlop \
  -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO
```

## Use

1. Launch, tap the key icon.
2. Grant `/private/var/mobile/Media` first. Grants persist until reboot.
3. Browse, edit, rename, delete, zip/unzip.
4. Escape log lives behind the text icon — read it when a grant fails.

## Notes

- `com.apple.developer.siri` is in the entitlements but unsigned IPAs drop it.
  The escape still runs; if the XPC call is refused on your build, sign with a
  profile that keeps that entitlement.
- Depth of the `../` climb is derived from the resolved provider root and
  brute-forced ±1, so it self-corrects across iOS versions.
- Optional: set `PRODUCT_BUNDLE_IDENTIFIER` to `com.apple.mobile.MobileHouseArrest`
  in `project.yml` if you have a paid cert — that additionally unlocks the MCM
  container path FilzaSlop uses. Free accounts cannot register that ID.
- Grants are per-boot (kernel HMAC key). Re-grant after restart.
- Experimental. Expect to patch when Apple fixes the bookmark validation.

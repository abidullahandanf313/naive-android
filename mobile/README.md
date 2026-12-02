# Naive for Android

This is the native Flutter Android client. The UI is built with Flutter widgets; Kotlin hosts the Android method/event channels, foreground download service, notifications, and MediaStore access. The Android downloader uses `youtubedl-android` and its bundled FFmpeg.

## Build

From this directory, with Flutter and Android SDK installed:

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64
```

The release command builds `arm64-v8a` and `x86_64` APKs. APKs are written to `build/app/outputs/flutter-apk/`.

## Current scope

On first launch, the app asks the user to prepare yt-dlp and FFmpeg. Both are bundled in the Android package and initialized into app-private storage; no separate binary download is needed for setup. The header's update action updates yt-dlp to its stable release. FFmpeg is bundled with the app and updates when a newer app version is installed.

The app has three bottom-bar actions: Home, Downloads, and Website. Website opens `https://naiveextra.site` in the device's default browser. Video lookup, format selection, queued background downloads, phase-aware progress from preparation through downloading, merging, and saving, progress notifications, cancellation, pause/resume with persisted paused-job metadata, persistent download history, and saving to `Downloads/Naive` are implemented. TikTok metadata and CDN links are resolved through the Vercel API, keeping the `TIKWM_API_KEY` server-side. TikTok media downloads now run on-device: HD combines TikWM video with yt-dlp audio using the bundled FFmpeg executable; Normal downloads TikWM's standard video/audio. TikTok thumbnails come from TikWM metadata. If yt-dlp reports HTTP 403 or YouTube's "sign in to confirm you're not a bot" challenge, the app updates the stable extractor and retries once. For videos requiring a signed-in YouTube session, use the cookie icon in the header to import a Netscape-format `cookies.txt` exported from a browser signed in to YouTube; the file stays in Android's private, non-backed-up app storage, is attached only to YouTube links, and can be removed from the same dialog. Treat the file like a password; cookies can expire, and YouTube may still reject a session. Resuming passes `--continue` to yt-dlp so it can continue from partial files. Account access and Premium upgrade requests use the Vercel HTTPS API; build with `--dart-define=NAIVE_API_URL=https://your-project.vercel.app` after deploying and replace the example host with the project's actual domain. Account email login, signup verification, password reset, logout, and Premium-key redemption are native; the refresh cookie is stored with Android secure storage. Google sign-in and Premium purchases are not connected.

## Vercel API setup

The repository includes Vercel Functions for TikTok resolution, account/authentication, and Premium upgrade requests. The TikTok download job itself is intentionally not hosted as a function: Android downloads the media and performs the HD merge locally, avoiding Vercel's serverless execution limits and ephemeral storage. This is not a drop-in deployment for the legacy Express website API: the old browser-based download jobs, transcription, feedback, and updater routes remain in `server.js` and are not served by these Vercel functions.

1. Import this repository into Vercel with the repository root as the project root. `vercel.json` serves `public/` and configures the API functions.
2. Add the environment variables needed by the functions in Vercel Project Settings. Required for auth: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`, `RESEND_API_KEY`, and `RESEND_FROM`. Required for TikTok: `TIKWM_API_KEY` (or `TIKWM_KEY`). Required for Premium upgrade requests: `UPGRADE_REQUEST_URL`. `SUPABASE_JWKS_URL` may be added for compatibility, but these functions do not currently read it. Keep all secret values in Vercel; do not put them in Flutter or source control.
3. Apply `supabase/auth-codes.sql` to the Supabase project before using email signup or password reset. Premium redemption also requires the existing Premium schema/RPC setup.
4. The Android app defaults to `https://naive-android.vercel.app`. To use a different deployment, override it when building with `flutter build apk --release --dart-define=NAIVE_API_URL=https://your-project.vercel.app`.

No Railway host is used as a fallback. Build with the deployed Vercel domain before using TikTok lookup, account, or upgrade-request APIs. The Vercel code does not host the old persistent `/api/download` job API; the native Android client uses local downloads for TikTok instead.

`youtubedl-android` and its FFmpeg module are GPL-3.0 licensed. Review the license and distribution requirements before publishing this app.

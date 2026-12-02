# Naive: fast local video downloader

Paste a link (YouTube, TikTok, Facebook, Instagram: video, reel, playlist, channel) or search by name, pick any quality/format that is available, and download. Runs on your own PC.

**Flow (same idea as YoutubeDownloader):** resolve query (video, then playlist/channel, then search) -> fetch every available format -> quality dialog + filename template (`$title $author $id $date`) -> download with 8 parallel fragments -> FFmpeg merges video+audio (+subtitles) and embeds tags/thumbnail -> live progress and a queue (3 at once).

Engine: **yt-dlp + FFmpeg** (the actively maintained engine behind most downloaders; YoutubeExplode is .NET and would need a C# host).

## 1. Install (PowerShell as Administrator)

```powershell
winget install --id OpenJS.NodeJS.LTS -e
winget install --id yt-dlp.yt-dlp -e
winget install --id Gyan.FFmpeg -e
```

**Close PowerShell and open a new Administrator PowerShell** so PATH refreshes, then check:

```powershell
node -v; yt-dlp --version; ffmpeg -version
```

## 2. Run

```powershell
cd C:\path\to\naive
npm install
npm start
```

Open **http://localhost:3000**. When a download is ready, your browser saves it into its own Downloads folder (see the next paragraph).

**Downloads go straight to your browser:** there is no Downloads tab and no progress inside the site. Tap a quality and the browser's own download starts at once, so it appears in Chrome's / Safari's / Android's normal download list and is saved in the device's own Downloads folder. Behind that download the server prepares the file (merging, converting) and sends it as soon as it is ready, so the browser's bar fills when the file arrives. Cancelling the download in the browser also stops the work on the server. The copy on the server is only a short hand-off and is removed 15 minutes after it is ready (`FILE_TTL_MIN` changes the time, `KEEP_SERVER_COPY=1` keeps every file in the `ClipGrab` folder).

**Using it from a phone:** start with `$env:HOST = "0.0.0.0"` (see options below), then open `http://<your-PC-IP>:3000` on the phone (same Wi-Fi). The phone's browser saves the video straight into the phone's own Downloads folder. Only do this on a network you trust; the app has no password. Or run Naive directly on the phone (Termux).

If PowerShell blocks npm ("running scripts is disabled"):

```powershell
Set-ExecutionPolicy -Scope Process Bypass
```

## Options (set before `npm start`)

```powershell
$env:DOWNLOAD_DIR = "D:\Videos"   # save location (default: <your Downloads>\ClipGrab)
$env:HISTORY_FILE = "D:\history.json"  # where the download list is kept
$env:HOST         = "0.0.0.0"     # allow phones / other devices on your network
$env:CONCURRENCY  = "4"           # parallel downloads
$env:PORT         = "8080"
$env:COOKIES_BROWSER = "chrome"    # login for Facebook / Instagram (see below)
$env:COOKIES_FILE    = "C:\\cookies.txt"  # or a cookies.txt file instead
```

## Facebook and Instagram

Paste any Facebook video / Watch / reel / `fb.watch` link or any Instagram reel / post / video link into the box and (the search starts by itself, no button), exactly like YouTube. They use the same yt-dlp + FFmpeg engine, so you get the same quality picker, MP3/M4A audio-only option, real progress ring, queue and history. Facebook and Instagram files are always saved as **MP4** (they do not serve WebM).

- **Instagram posts with several videos** open as a list; tap one to download it, or use **Queue All**.
- **File names:** Facebook and Instagram captions are long and full of hashtags and emoji, so Naive saves them under a short clean name (the view/reaction counts, hashtags and emoji are dropped, max ~70 characters). This also keeps the full path under the Windows 260-character limit.
- **Plays everywhere:** Facebook and Instagram sometimes serve video (AV1, VP9, HEVC) that Windows players cannot show, so you would only hear sound with a cover picture. Naive now prefers H.264, checks every finished download with FFmpeg, and automatically converts it to a normal H.264 MP4 if needed (the row shows "Converting to MP4 (H.264)" for a few seconds). If a link truly contains no video, it says so instead of saving an audio file.
- **Videos and reels only.** Photos (and photo slides inside a post) are skipped.
- **Share links work too**, e.g. `facebook.com/share/r/...`, `fb.watch/...` and `instagram.com/share/...`; Naive first follows them to the real reel/video address.
- **Private, age-restricted or rate-limited videos** (and many Instagram posts) need you to be logged in. Tell Naive to borrow your browser login (it is only used for Facebook / Instagram links, never for YouTube or TikTok):

```powershell
$env:COOKIES_BROWSER = "chrome"            # or edge, firefox, brave ...  (close the browser first if it errors)
# or use an exported cookies.txt (Netscape format, e.g. from a "Get cookies.txt" extension):
$env:COOKIES_FILE = "C:\path\to\cookies.txt"
```

Set it in the same PowerShell window before `npm start`. If you see the "needs you to be logged in" message, that is what it means. Use a throw-away account if you are worried about Instagram rate limits.

Facebook and Instagram change their pages often. If one stops working, update the engine first: `winget upgrade yt-dlp.yt-dlp`.

## Pause and resume

Every active download has a round button in the App Store style: a blue progress ring with **pause** (two bars) in the middle. Tap it to pause; the ring shows a **play** triangle and the partial file is kept. Tap it again and the download continues from where it stopped (it does not start over). The small **x** next to it cancels and deletes the partial file. A video that is already in its last "Converting to MP4" step cannot be paused for those few seconds.

## Quality names and file names

Video qualities are listed once each as `2160p - 4K Ultra HD`, `1440p - 2K Quad HD`, `1080p - Full HD`, `720p - HD`, `480p - ED`, `360p - SD`, `240p - SD`, `144p - LD`. There are no MP4 / WEBM rows and no file sizes; MP4 is used whenever it exists. Vertical videos (reels, Shorts) are named by their real resolution (a 1080x1920 reel is "1080p - Full HD"). The file name picker is gone: every file is saved under the video's own title in your Downloads folder (`ClipGrab` subfolder, change it with `DOWNLOAD_DIR`).

## Design (phone first)

The layout is sized for phones first (320 to 430 px wide) and grows on tablets and desktop. Text is 14 px on phones (15 px on large phones, 16 px on desktop), all text, headings included, uses the Bricolage Grotesque font (bundled in `public/fonts`, so it also works offline), and the search box text stays at 16 px so iPhones do not zoom in when you tap it. On phones:

- the quality sheet slides up from the bottom edge like an iOS sheet; held sideways it stays compact
- the Paste button becomes a clipboard icon, "Find Video" becomes "Find" on very narrow screens, and the four site pills scroll sideways
- download rows show a 2-line title, a clear status line, and 34 px round buttons that are easy to hit
- the bottom tab bar and sheet respect the iPhone notch and home bar (safe areas)

Icons and animations: the **heart logo** (from `etcs.zip`) is the header logo, browser icon and "Add to Home Screen" icon. From `mix.rar`: the **home** animation plays on the Discover tab, the **search** icon sits in the search box, the **downloads folder** icon is the Downloads tab, "Open folder" button and empty state, the **play** icon opens a finished file, the **delete** icon removes a row, an animated **check mark** appears on a finished download and an animated **info** icon on a failed one. The PNG icons take the surrounding text colour, so they also work in dark and light mode. The tick and info marks are plain SVG drawn with CSS, so there is no animation library to load.

## Speech to Text (top right of the header)

Tap **Speech to Text** at the top right to open the transcriber: choose or drop an audio file (MP3, WAV, M4A, AAC, FLAC, OGG, WEBM, up to 200 MB), tap **Transcribe Audio**, then edit, **Copy** or **Download** the transcript as `.txt`. Pick the **spoken language** (English, Urdu, Hindi or Arabic) in the dropdown on the file card before you transcribe. Naive also listens to the recording to check your choice: if you pick the wrong one (for example English for an Urdu recording) you get a "Wrong language selected" message and the dropdown switches to the language it heard. Urdu and Hindi sound almost the same, so between those two your choice is always respected. After transcribing, the dropdown in the result footer lets you re-run the same audio in another language without uploading it again. Urdu, Hindi and Arabic transcripts use a matching script font (loaded from Google Fonts only when needed). The back arrow, Esc, or your phone's back button return to Naive.

Setup (one time): copy `.env.example` to `.env` next to `server.js` and put your keys in it. **English** uses ElevenLabs Scribe and **Urdu / Hindi / Arabic** use AssemblyAI (AssemblyAI is also used as a second opinion when an English transcript looks unsure):

```
ELEVENLABS_API_KEY=your_elevenlabs_key
ASSEMBLYAI_API_KEY=your_assemblyai_key
```

Restart Naive. The keys stay on the server and are never sent to the browser. You can also set them as environment variables (for example `$env:ELEVENLABS_API_KEY = "..."`), which take priority over `.env`. Without the matching key the page opens normally and tells you that language is not set up yet. Uploaded recordings are kept in a temporary file for about 2 hours so you can re-run them in another language, then deleted. Files: `public/stt.css`, `public/stt.js`, the `#stt` block in `public/index.html`, and the `/api/transcribe` routes in `server.js`. Audio is sent to ElevenLabs (English) or AssemblyAI (Urdu, Hindi, Arabic) for transcription, so only use it with recordings you are happy to send there.

## App icon

`app-icons/` holds the full icon pack (fire and ice heart) for the future apps: `apple-devices/AppIcon.appiconset` for Xcode (iOS, macOS, watchOS), `android/` for Android Studio (mipmap folders, adaptive icon, Play Store icon). The artwork is a transparent heart; the App Store needs an opaque icon, so put it on a solid or gradient background first (`public/icon-512.png` shows one way). The website uses the same heart.

## TikTok audio (voice + music), real quality only

TikTok videos download exactly as before (HD / Standard, no watermark). The **Audio** tab offers the real audio of the video, and **every number shown is measured, never assumed**:

- **M4A (original)**: TikTok's own AAC track copied untouched (no re-encode, no quality change). The label shows the bitrate FFmpeg reads from that track, for example `M4A · 128 kbps (original)`.
- **MP3**: the same track converted to MP3 **at the same bitrate as the source** (a 128 kbps source gives a real 128 kbps MP3, a 96 kbps source gives 96). There is no fake "320 kbps": converting 128 kbps audio to 320 kbps MP3 only makes a bigger file, not better sound.
- If the bitrate cannot be read before downloading, the label says just `M4A (original)` / `MP3` with no number. After the download, the Downloads row shows what the saved file really is (read from the file itself).

**Full mix, voice + music (yt-dlp)** is a third audio option, listed first in the Audio tab. It follows the method of the separate TikTokAudioDownloader project: yt-dlp downloads TikTok's own clean H.264 copy of the video (its audio track is the finished mix of voice and music), and FFmpeg turns that track into an MP3. TikWM is **not** used for this audio; it is only used to look the video up (title, cover, author) and for the video downloads. TikTok's own formats (`h264_*`) are tried one by one, so if one answers `403 Forbidden` the next one is used. The MP3 is encoded at 192 kbps, or at the source's bitrate if that is higher (never above 320). The label before downloading has no number because it is not known yet; **after the download the Downloads row shows what the saved file really is**, read from the file itself. Pause, resume and cancel work as for any other download (resuming restarts the TikTok download).

The two options below keep working as before.

It uses the full mix inside the video (speech and music together), not TikTok's separate "music" file. The video is fetched through the same TikWM link the video downloads use (this fixed `HTTP Error 403: Forbidden`, which happened because TikTok blocks yt-dlp from fetching the media directly). If one copy returns 403, Naive tries the next one: Standard, then HD, and the watermarked copy only as the very last resort. The audio is then extracted with FFmpeg; the song title, channel name and cover picture are saved as tags.

## Audio from YouTube and other sites

The bitrates listed are the ones the site really reports for each stream, for example `M4A · 130 kbps (original)`, `OPUS · 136 kbps (original)`, `MP3 · 128 kbps`. M4A and OPUS are saved untouched; MP3 is encoded at the bitrate of the best source stream (rounded to the nearest standard MP3 rate). The best real quality is listed first. If a site does not report a bitrate, no number is shown.

## Look and feel (v2)

- **Logos:** the YouTube, TikTok, Facebook and Instagram PNGs (`public/img/icons8-*-logo-94.png`) replace the text pills.
- **Search:** the box shows a **Paste** button while it is empty. Paste or type a link (or a name) and the search starts by itself, there is no Find button; the button turns into a small **x** that clears the box. Enter still searches at once. Typing a new link while one is loading cancels the old lookup.
- **Finished download:** a tick that draws itself (plain SVG + CSS) shows on the finished row and in a small "Download complete" notice at the top (tap it to open Downloads).
- **Animations:** light and fast (opacity + transform only, under 0.3 s): the app fades up on open, tabs fade in, and the quality sheet, update window and Speech to Text slide + fade both when they open and when they close. The old macOS genie and the loading illustration are gone.
- **Speed:** no artificial waits, shorter animations, each animation file is loaded once, and for TikTok the format list is read while you look at the quality sheet.

## Quality lists (clean names)

The Video tab shows only the qualities the video really has, named like this: `16K (8640p)`, `8K (4320p)`, `4K (2160p)`, `2K (1440p)`, `Full HD (1080p)`, `HD (720p)`, `SD (480p)`, `SD (360p)`, `LD (240p)`, `MD (144p)`. Vertical reels are named by their short side. The best row carries the "good quality" icon (`public/img/icons8-good-quality-32.png`).

For Facebook the row you tap is still downloaded by its exact format id and merged with the best audio into an MP4 (the FB downloader method: `<id>+bestaudio/<id>/bestvideo+bestaudio/best`); when a resolution exists as both H.264 and AV1, H.264 is used because it plays everywhere.

The Audio tab lists only the MP3 bitrates the source really has, from `MP3 (320 kbps)`, 256, 192, 128, 96 down to `MP3 (64 kbps)`. A source with about 128 kbps audio shows 128, 96 and 64; one with real 256 kbps shows 256 and everything below. If the bitrate cannot be read, 128 is the top. Add `MP3_CAP_SOURCE=0` to `.env` to always list the full ladder. For TikTok every row uses the video's full mix (voice + music).

**Video list:** the recommended row is **Full HD (1080p)** (green row + thumbs-up icon) even when 2K or 4K exist. If the video has nothing above 1080p, the best quality is recommended instead.

The rows carry no number because the real bitrate is measured from the finished file and shown in Downloads. All icons are non-draggable, non-selectable and non-clickable.

## Updates (the button at the top right)

The update button checks for a newer version in the background (at start and every 30 minutes). While a new version exists and you have not looked at it yet, a red bell sits on the button; opening the update window clears it. With no update (or after updating) the window says **You are already up to date**. "Update now" opens the download link you publish. Tell Naive where to look before `npm start`:

```powershell
$env:UPDATE_URL  = "https://example.com/naive.json"   # a JSON file: { "version": "1.1.0", "notes": "What is new", "url": "https://example.com/download" }
# or, if the project lives on GitHub releases:
$env:UPDATE_REPO = "owner/repo"
```

The version Naive compares against is `version` in `package.json`. Without `UPDATE_URL` / `UPDATE_REPO` the window says you are up to date and mentions that no update source is set.

## Troubleshooting

- **Error / 403 / "Sign in" / nothing found:** YouTube changes often. Update the engine: `winget upgrade yt-dlp.yt-dlp`
- **"yt-dlp not found":** reopen PowerShell after installing, or set `$env:YTDLP = "C:\full\path\yt-dlp.exe"`
- **Faster still:** `winget install aria2.aria2` is not required; the built-in 8-fragment downloader is already quick.

Only download content you own, that is licensed for it, or that you are otherwise allowed to save. Downloading may breach the Terms of Service of YouTube, TikTok, Facebook or Instagram.


## Speed notes (phone-only build)
- The layout is phone-only: on a computer the app shows as a centred phone-width column (no tablet or desktop layouts).
- The first load is about 120 KB (the font is a 76 KB Latin subset, pictures are WebP or optimized, text files are sent gzipped).
- The Discover tree is now a still picture (`img/tree.webp`, the final frame of the old animation).
- `sw.js` (service worker) keeps the app on the phone so repeat opens are instant. Browsers only allow it on `localhost` or https, not on a plain `http://192.168...` address. After editing a file, open the app twice to see the change, or change `VERSION` in `sw.js`.
- Downloads, searches and live updates (`/api/...`) are never cached.

## First-launch agreement
On the first launch (before the home screen) Naive shows "Welcome to Naive" with the Terms of Use & Disclaimer and Privacy Policy links, the lawful / Islamic-purpose line, an unchecked checkbox, and **Exit** / **I Agree & Continue** (disabled until the box is ticked). The full text lives in `public/terms.html` (made from your disclaimer file). The choice is remembered in the browser (`naive.terms`); to show it again, clear the site data or change the date in `index.html` (two places: the head script and the `setItem` in the gate code). Exit tries to close the window; if the browser refuses, an "Agreement needed" screen is shown instead.

## Header link + smooth tabs
- A link icon sits left of the Speech to Text icon in the header and opens https://naive-tan.vercel.app in a new tab (change the address in `index.html`, search for `webLink`).
- Switching Discover / Downloads is instant: the tab button reacts first, the hidden page stays prepared (`content-visibility`), and download rows only animate when they are really new.

## Icons and fonts (phone build)
- All icons come from one inline SVG sprite at the top of `<body>` in `index.html` (your `only svgs` files: home, Downloads, folder, play, remove, download-note, new-audio, manu, website-naive, update, speech-to-text; plus a small drawn copy icon). They take the text colour, so no icon images are loaded any more.
- The bottom tabs are icon-only (home / Downloads). The top-left menu icon opens a dropdown with Speech to Text, Website and Update (icons only; a red dot on the menu icon shows when an update is waiting). Another Audio, Paste, and the row buttons are icon-only too.
- Text uses Crimson Pro (`fonts/crimson-pro.woff2`, justified, hyphenated, line-height 1.45); headers (Naive, Download anything, Downloads, Speech to Text...) keep Bricolage Grotesque. Change `--sans` / `--serif` at the top of the CSS to switch.

**Premium (coming soon):** the gold diamond at the top right opens a plans page with a Free / Pro comparison chart. Buying is not live yet, so the Upgrade button only says "coming soon", and nothing in the app is limited by the plan yet. Speech to Text is a normal tab and switches instantly (no slide animation).


## Premium "Request Upgrade" form

The Premium card's **Request Upgrade** button opens a form (name, WhatsApp number, optional description). The page sends it to `POST /api/upgrade-request` on your own server, which checks it and passes it on to your collector script. Visitors never see where requests go.

Setup:

1. Deploy your Apps Script as a **Web app** (Execute as: *Me*, Who has access: *Anyone*) and copy its `/exec` URL.
2. Put it in `.env` next to `server.js`: `UPGRADE_REQUEST_URL=https://script.google.com/macros/s/.../exec`
3. Restart Naive.

Details: the server sends `name`, `whatsapp` and `description` as form fields. An empty description is sent as `No description`, so a script that requires a description keeps working. Text that starts with `=`, `+`, `-` or `@` gets a leading apostrophe so a spreadsheet can't run it as a formula, and the WhatsApp number is always stored as text (a leading `0` is kept). The script must answer with a page containing `Saved successfully` (the one you have does). Spam protection: a hidden trap field plus at most 10 requests per 10 minutes per IP.


## Paste button on a phone

The Paste button reads the clipboard, and phone browsers only allow that on **https** or `localhost`. Opening Naive from a phone at a plain `http://192.168.x.x:3000` address works for everything else, but the button then falls back to "Tap and hold the box, then choose Paste." (the message says when this is the reason). To get the one-tap Paste on a phone, open the app over https (a deployed copy, or a tunnel such as Cloudflare Tunnel / ngrok). The first time, Android Chrome asks to allow clipboard access and iPhone shows a small "Paste" bubble to tap.


## Sign in / sign up (Supabase + Resend)

Page: `/login.html` (the profile icon on the Premium page opens it). Accounts live in Supabase, emails are sent with Resend.

- **Email sign-up:** email, then name and password, then a **6-digit code** is emailed (Resend). The account is only created in Supabase after the right code is typed. Codes last 10 minutes, allow 5 tries, and can be resent every 45 seconds.
- **Log in / forgot password:** an existing email asks for its password. "Forgot password?" emails a 6-digit code and lets the person choose a new password.
- **Google:** one tap, no code. Supabase does the sign-in.
- The session is an httpOnly cookie (page scripts can never read it). Signed-in people see their initial or photo on the Premium page, with a Log out button.

Setup:

1. Put the keys in `.env` (names are in `.env.example`): `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`, `RESEND_API_KEY`, `RESEND_FROM`. The secret key stays on the server and is never sent to the browser.
2. **Resend:** `onboarding@resend.dev` only delivers to your own Resend email address. To email everyone, verify a domain in Resend and set e.g. `RESEND_FROM=Naive <noreply@yourdomain.com>`.
3. **Supabase, Google:** Authentication, Providers: turn on Google and paste its client ID and secret (Supabase shows the callback URL to give Google).
4. **Supabase, redirect address:** Authentication, URL Configuration, Redirect URLs: add `http://localhost:3000/login.html` and the same for your real address (e.g. `https://your-domain.com/login.html`). Without this, Google sign-in returns an error.
5. Keep the **Email** provider switched on in Supabase (accounts are created through it). Restart Naive.

Notes: pending codes are kept in memory, so restarting Naive cancels codes that were just sent (people simply ask for a new one). Passwords need at least 8 characters.


## Font families

`public/fonts.css` lists every font family you can use anywhere in the app, as CSS variables (`font-family: var(--ff-lora);`) and as classes (`class="ff-lora"`). Besides the built-in Bricolage Grotesque, Crimson Pro and Poppins (stored in `public/fonts/`), these come from Google Fonts: Space Mono, Marcellus, Abril Fatface, Syne, Sanchez, Courier Prime, Gravitas One, Redaction, Redaction 10, Redaction 20, Lora and JetBrains Mono.

They are linked in the `<head>` of `index.html` and `login.html`. The link does not hold up the page, and a font file is only downloaded when something on the page uses that font. Marcellus, Abril Fatface and Gravitas One only come in one weight (400), so avoid `font-weight: bold` with them. To add another family, add its name to the Google Fonts link in both pages and a line to `fonts.css`.


## Forms look (request form design) and the Feedback form

Every form (login / sign up, Request Upgrade, Feedback) and the Premium plans page use the design of `request_form.html`, written as plain CSS in `public/rf.css` (no Tailwind needed): light grey page, white rounded inputs, teal `#42bec7` pill buttons, Inter font, and a phone-shaped frame on wide screens. To change the look of all forms at once, edit `rf.css`.

**More menu** (bottom bar): *Videos* slides open a small list (Instagram, Pixabay; both open in a new tab), *Editing Tools* opens Pinterest in a new tab, *Feedback* opens the Feedback form.

**Feedback form:** name and WhatsApp number are optional, the message is required. It goes to `POST /api/feedback` and is stored with the same collector as upgrade requests (the row says `Not given` for anything left empty, and the message starts with `[Feedback]`). To keep feedback in a separate list, set `FEEDBACK_REQUEST_URL` in `.env` (see `.env.example`).


## How download progress works

The bar under the search box shows the server's real work, never a timer:

- **Downloading:** counted in real bytes. For video plus audio, yt-dlp reports the size of each piece, so one bar runs 0 to 100% across both and never falls back when the audio starts. TikTok shows its own real percent.
- **Finishing steps** (joining video and audio, adding the cover picture, ...): the bar is full and pulses, with the step's name. When FFmpeg does the work (converting to H.264, extracting or converting audio) the bar shows FFmpeg's real percent, speed and time left.
- **Done:** only then is the file handed to the browser, so it lands in the browser's Downloads list at once and complete (no half-empty entry while it is prepared). If a phone blocks the automatic save, the card's **Save to device** button does it. The server keeps the file for 15 minutes.


## TikTok key (TikWM) and the audio names

**TikWM key:** TikTok links need your TikWM API key. Set `TIKWM_API_KEY` in Railway's service variables, or put `TIKWM_API_KEY=your-key` in `.env` next to `server.js` (see `.env.example`), then restart or redeploy the server. Existing `.env` files using `TIKWM_KEY` continue to work. No key is stored in the code or sent to the app; without it Naive starts normally and reports that TikTok is not configured. Keep `.env` private: do not share, zip or upload it.

**Audio names** (the earlier `MP3 (128 kbps)` names are replaced):

- `HD audio (128 kbps)`: made by **yt-dlp + FFmpeg**. Every audio row for YouTube, Facebook, Instagram and TikTok's "full mix" is named this way. Only bitrates the source really has are listed. The file is saved as MP3.
- `Audio` (TikTok only): made from **TikWM's** own video (it is downloaded from TikWM and FFmpeg takes the audio out), saved as MP3 at the video's real bitrate, which is shown when it can be read (for example `Audio (128 kbps)`). It still works if TikTok blocks yt-dlp.

**If yt-dlp cannot get TikTok's own copy** (error "Requested format is not available"): `HD audio` first asks for "the best H.264 copy TikTok offers right now" (it does not depend on format names, which TikTok changes), then tries the exact names from the list, then TikTok's generic MP4. If all of that fails, Naive does not give up: it takes the TikWM copy of the same video instead, and the card says so ("TikTok blocked its own copy, so the TikWM copy is used"). The sound is the same. Updating yt-dlp (`winget upgrade yt-dlp.yt-dlp`) is still worth doing when this note appears often.

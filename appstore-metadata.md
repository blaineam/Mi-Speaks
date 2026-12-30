# Mi Speaks — App Store metadata

<!-- Pulled from App Store Connect. Edit, then: rocket meta Mi Speaks -->

## name
Mi Speaks: Text to Speech

## subtitle
Listen to PDFs, books & pages

## description
Listen to anything you would otherwise have to read. Open a PDF, paste an article or photograph a page, and Mi Speaks reads it aloud while each word lights up.

Reading is free, with no time limit. The voices run on your device, so it works in airplane mode, and system voices and Studio Voices never send your text to the cloud.

STUDIO VOICES — PREMIUM
Twenty-eight neural voices, American and British, male and female. They run entirely on your iPhone: nothing you read is ever uploaded, and they work in airplane mode. Blend two voices together to make one of your own.

ELEVENLABS VOICES — PREMIUM, OPTIONAL
Have an ElevenLabs account? Use your own voices with your API key and credits. Nothing is sent until you allow it; then the text being read goes to ElevenLabs. Needs a connection. Heard passages are saved, so replays use no credits. Audio export isn't available with these voices. ElevenLabs limits its free plan to non-commercial use.

READ ALONG
Every word is highlighted as it is spoken. Import a PDF and you can follow along on the real page, with the word lit where it actually sits — not a transcription of your book, but your book.

FIND YOUR PLACE
Jump straight to any chapter of an imported PDF. Mi Speaks remembers where you stopped, on every device. Skip from chapter to chapter right from the lock screen.

BEFORE YOU PUT THE PHONE DOWN
Studio Voices need no connection once they are installed, but generating them uses the graphics processor, and iOS will not run that while an app is off screen. Prepare Full Document renders every sentence up front — after that there is nothing left to generate, so it plays to the end with the screen locked, in another app, or on a flight. And if you haven't prepared a document, reading still doesn't stop: any passage that isn't ready yet is read in your own system voice, and Mi Speaks offers to prepare the rest for next time.

FREE, WITH NO TIME LIMIT
+ Read documents of any length
+ Import text, PDFs, photos of pages, and anything from the share sheet
+ Live word highlighting, background playback, lock screen controls
+ PDF page view and chapter navigation
+ Keep 3 documents in your library, each remembering where you left off
+ Resume Reading widget on the home and lock screen
+ Works completely offline

PREMIUM ADDS — IN-APP PURCHASE
* Studio Voices — all 28, on device
* An unlimited library, in sync across iPhone, iPad and Apple Watch
* Every playback speed from 0.5x to 2x, plus Turbo
* Export anything to an audio file you can keep
* Your own ElevenLabs voices, with your API key (needs a connection)

Premium is an optional in-app purchase: a Monthly or Yearly auto-renewing subscription, with a 7-day free trial on the Yearly plan. There is also a one-time Lifetime purchase if you would rather not subscribe.

Studio Voices need a one-time download of about 325 MB.

This uses Apple's Standard Terms of Use (EULA):
https://www.apple.com/legal/internet-services/itunes/dev/stdeula/

## keywords
read,aloud,reader,audiobook,tts,voice,natural,neural,offline,dyslexia,article,document,study,scan

## promotional_text
Reading aloud is free, with no time limit. Premium, an in-app purchase, adds 28 on-device Studio Voices. Try Yearly free for 7 days.

## whats_new
A new plans screen that shows what Premium gives you, with prices and terms always in view. Also fixes for purchases and read-aloud clips.

## marketing_url
https://wemiller.com/apps/mi-speaks/

## support_url
https://wemiller.com

## privacy_policy_url
https://wemiller.com/privacy/

## review_notes
Open-source components, compiled into the app: MLX Swift (Apple, MIT) for on-device inference, the Kokoro-82M speech model and the Misaki pronunciation engine (Apache 2.0), and MillerKit, the developer's own library (MIT). None of them collect data. The optional Studio Voices model downloads from Apple-hosted Background Assets, with a Hugging Face mirror as a fallback. The developer collects no data: system voices and Studio Voices are generated on the device.

NEW IN 2.1.0, OPTIONAL: ElevenLabs voices (Premium). The user enters their own ElevenLabs API key (Voice list > ElevenLabs Voices), turns on 'Use ElevenLabs voices' and accepts an alert saying what is sent. Only then, while an ElevenLabs voice reads, is the text being read (plus a little just ahead) sent over HTTPS from the device to api.elevenlabs.io with that key, using the user's own credits. Previews send a short sample sentence; listing voices sends the key. The developer runs no server for this and receives neither key nor text. The key stays in this device's Keychain. Everything else in the app works without an ElevenLabs account. It uses only public, documented Apple APIs.
The app is designed to be a utility tool similar in function to that of Speechify and several others, but at a lower price point and adds the functionality to export the spoken text to an audio file.

## availability
<!-- Store policy — applied by: rocket territories "Mi Speaks" --apply
     (_shared/rocket/docs/compliance.md)
     Available in the EU as a non-trader (owner call 2026-09-09). Trader status stays
     undeclared because it would publish a home address; the owner accepts that Apple may
     remove the app from the EU rather than withdrawing it pre-emptively.
     Encryption is exempt (plist NO), so no ANSSI filing applies and France rides with the EU.
     China stays out (owner call 2026-11-16: removed from mainland distribution). -->
exclude: china
new_territories: yes

## price
<!-- Base-territory (USA) customer price — applied by: rocket price "Mi Speaks" --apply -->
free

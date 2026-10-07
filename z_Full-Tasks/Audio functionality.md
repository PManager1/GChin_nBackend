Voice Messages: Developer Instructions
Goal
Add voice messages to the existing in-app chat between customer and driver. Hold a button, record, release, and the other person can play it. This reuses our existing Messages service, Phoenix Channels, and Cloudflare R2 image-upload flow. It is not a live call feature.

Hard Constraints
Cloudflare R2 only for file storage. No AWS account or any other third-party storage or voice service (no Twilio, Agora, LiveKit, etc.).
Native only: Swift/AVFoundation on iOS, Kotlin/Android media APIs on Android. No cross-platform audio SDKs.
Note: R2 speaks the S3 API, so the same signing approach used for images works. This does not involve AWS. Reuse whatever we already use for image uploads.
Push notifications continue to use the platform services (APNs/FCM) that chat already uses. No new vendor.
Reuse What Exists
Voice messages should be a new message type (type: "voice") in the existing messages service, next to text and image. Follow the image flow wherever possible: presigned upload, confirm, channel broadcast, push. Do not build a separate system.

User Flow
User presses and holds the mic button in the chat. The app starts recording and shows a timer.
Release to send. Slide away (or tap cancel) to discard.
App checks the order is still active and limits are not exceeded.
App requests a presigned upload URL from the backend for this order.
App uploads the audio file directly to R2.
App calls "confirm" with the object key and duration.
Backend validates, saves the message row, broadcasts over the channel, and sends a push if the recipient is offline.
Recipient sees a voice bubble (play button, duration, progress). On tap, the app fetches a short-lived signed GET URL and plays it.
Backend marks played_at when the recipient plays it (sender sees a "played" indicator).
Audio Specs
Setting	Value
Format	AAC in .m4a (works natively on both platforms)
Channels	Mono
Sample rate	22.05 or 44.1 kHz
Bitrate	32-64 kbps
Max length	60 seconds per message
Min length	1 second (discard shorter accidental taps)
Max file size	1 MB
A 60-second recording at these settings is roughly 250-500 KB.

iOS
Record: AVAudioRecorder (kAudioFormatMPEG4AAC). Configure AVAudioSession (.playAndRecord). Request mic permission with a clear usage string.
Play: AVAudioPlayer or AVPlayer. Pause or stop if the user leaves the chat.
Android
Record: MediaRecorder (output format MPEG_4, encoder AAC). Request RECORD_AUDIO permission at first use.
Play: ExoPlayer or MediaPlayer. Release the player when leaving the screen.
Both
Auto-stop recording at 60 seconds.
Handle interruptions (incoming phone call, app backgrounded): stop and discard or save as draft.
Show a clear message if mic permission is denied.
Retry failed uploads (up to 3 times with backoff) and show a "tap to retry" state.
Backend (Elixir / Phoenix)
Endpoints (mirror the image upload flow)
POST /orders/:id/voice/upload-url: validates, returns presigned PUT URL and object key.
POST /orders/:id/voice/confirm: validates the upload, creates the message.
GET /messages/:id/audio-url: returns a short-lived presigned GET URL (5-10 min expiry).
Storage
Private R2 bucket. No public URLs, ever.
Object key format: voice/{order_id}/{uuid}.m4a
Upload first lands under a pending/ prefix, then is moved or confirmed on success. Add an R2 lifecycle rule to delete anything left in pending/ after 24 hours (orphaned uploads).
Presigned PUT expiry: 5 minutes. Sign the Content-Type (audio/mp4) and Content-Length limit where supported.
Database
Add to the existing messages table (or a linked table):

type = "voice"
audio_key (R2 object key)
duration_ms
size_bytes
played_at (nullable)
deleted_at (nullable)
Confirm step (do not trust the client)
On confirm, the server must:

Verify the order is active and the user is the order's customer or assigned driver.
Check the object exists in R2 (HEAD request) and verify actual size is at or under 1 MB and content type is audio. If not, delete the object and reject.
Verify duration_ms is between 1,000 and 60,000.
Re-check all usage limits below (see Abuse Prevention).
Insert the message, broadcast on the order's channel, and send a push if the recipient is not connected.
Real-time and push
Broadcast the new voice message on the same Phoenix Channel used for chat (same payload shape as other messages, plus audio metadata, not the signed URL).
Push notification text: "Voice message from your driver/customer". Use the existing push setup.
Abuse Prevention and Limits
All limits should be server-enforced and live in config (not hard-coded) so we can tune them.

Limit	Default
Max length per message	60 sec
Max file size	1 MB
Max voice messages per order, per user	50
Max total recorded audio per order, per user	60 minutes (adjustable up to 120)
Rate limit	1 message per 2 sec; max 10 per minute per user
Max pending/unconfirmed upload URLs per user per order	3 at a time
Presigned URL expiry	Upload 5 min, playback 5-10 min
Behavior when a limit is hit:

Return a clear error code (voice_limit_reached, rate_limited, order_closed) and show a friendly message in the app (e.g., "Voice message limit reached for this order. You can still send text.").
Text chat stays available unless the order is closed.
Log violations so we can spot abusers.
Additional rules:

Only the customer and driver on that order can send, receive, or fetch audio for it. Check this on every endpoint, including audio-url.
Never expose phone numbers or R2 object keys that allow guessing. Keys use random UUIDs.
Add a "Report" option on a voice message (flags it for review).
Ending Voice Messaging When the Order Ends
When the order status becomes delivered, completed, or cancelled:

Immediately reject new upload-url and confirm requests (order_closed).
App hides or disables the mic button and shows "Chat closed."
Close or lock the channel for new voice messages, using the same trigger that already closes chat.
Any upload already in progress at the moment of closing should be rejected at confirm and its file deleted.
Past voice messages stay playable (read-only) for 7 days, then audio files are deleted from R2 (message row stays with deleted_at set and shows "Voice message expired").
Retention windows are configurable. Use an Oban job (or the existing scheduler) to delete expired R2 objects, or an R2 lifecycle rule on the voice/ prefix. Pick one and document it.

Testing Checklist
 Record, send, receive, and play on iOS to Android and Android to iOS
 60-sec auto-stop works; sub-1-sec recordings are discarded
 Mic permission denied handled gracefully on both platforms
 Recipient offline gets a push; recipient online gets it instantly
 played_at updates and the sender sees it
 Spoofed duration or oversized file is rejected at confirm and the object is deleted
 Every limit above triggers the correct error and UI message
 User not on the order cannot get an upload URL or audio URL
 After order completes: new sends blocked, mic disabled, history playable
 After retention window: audio deleted from R2, UI shows expired
 Poor network: upload retry and failure states work
 Bucket confirmed private (no direct public access)
Out of Scope (for now)
Live calls, masked phone calls, transcription, and voice-to-text. These can be added later if needed.



Additional: 

Older app versions. If someone hasn't updated, their app will receive a message type it doesn't recognize, and that can crash or show a blank bubble. Have the backend send a fallback text for older clients (e.g., "Voice message: update the app to listen"), or only send voice messages to app versions that support them.

Driver safety and hands-free use. Drivers shouldn't be tapping screens while driving. Consider a setting for auto-play of incoming voice messages (with a clear audio cue), and make the record button large and easy to hit. Also decide how audio routes: earpiece vs. speaker vs. Bluetooth/car audio. On iOS, make sure playback works even when the ringer switch is on silent.



Rollout and monitoring. Put it behind a feature flag so you can turn it off quickly if something goes wrong. Track basics like upload failure rate, average file size, and R2 storage growth so costs don't surprise you.
Smaller UX details. Pause playback when the user leaves the chat or gets a phone call, show a playback progress bar, handle low-storage and no-network states, and consider playing a short tone when recording starts and stops.



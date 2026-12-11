# Built-in NotiForward icon service

Users only enable **Show app icons** in Bark settings. No Cloudflare account, Worker URL, token, or Keychain setup is required. The app uses `https://notiforward-icons.ct106.workers.dev` automatically.

The app renders the actual macOS icon as a 128×128 PNG and uploads to `PUT /icons/<sha256>.png`. Only the icon bytes are uploaded: no notification text, app names, or bundle IDs. Images are publicly accessible by their content hash. Turning off the icon switch prevents extraction and upload.

Before sending image bytes, the app checks the content-addressed URL with HEAD. An existing PNG with the matching hash ETag is reused immediately, even for a new user with no local cache; only HTTP 404 triggers an upload. Errors, throttling, and timeouts do not trigger uploads. After a new upload, the app verifies an anonymous download against the local bytes. It caches URLs on disk for 24 hours and coalesces concurrent checks/uploads. Expired entries also go through HEAD rather than blindly uploading. R2 deduplicates unchanged icons across users. Icon changes produce a new URL. Both normal forwarding and test notifications continue without a custom icon on service failure. Icon errors are recorded only in internal logs; users see a delivery error only if the notification itself fails.

## Service operation (maintainers only)

This is a public, bounded icon-upload service rather than a client containing a shared secret. The Worker accepts only PNGs up to 256 KiB and 256×256 pixels, verifies the SHA-256 path, and limits uploads to approximately 30 per minute per source IP at each Cloudflare location. Rate limiting is not a global billing cap. Anonymous GET/HEAD serves individual objects; listing and deletion are not exposed. The R2 bucket remains private.

```sh
export CLOUDFLARE_ACCOUNT_ID=YOUR_ACCOUNT_ID
node --test worker.test.mjs
npx wrangler@4 deploy --dry-run
npx wrangler@4 deploy
```

The `ICONS` bucket binding and `UPLOAD_LIMITER` rate-limit binding are defined in `wrangler.jsonc`. A missing limiter makes uploads fail closed. The old `UPLOAD_TOKEN` secret is no longer used or distributed.

The macOS test suite covers zero-configuration uploads, anonymous downloads, cache expiry, concurrent requests, retries, disabling icons, and legacy settings migration.

Icons do not automatically expire. Cloudflare R2 Standard includes free storage and operations allowances, with separate Workers limits; usage above allowances can be billed. See [R2 pricing](https://developers.cloudflare.com/r2/pricing/) and [rate limiting semantics](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/).

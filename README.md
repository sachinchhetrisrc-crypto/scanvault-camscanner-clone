<p align="center">
  <img src="assets/scanvault_icon.png" alt="ScanVault Logo" width="112" />
</p>

# ScanVault

**100% Offline, Privacy-First Document Scanner for Android & iOS (Non-AI CamScanner Clone)**

ScanVault replicates every core document scanning, classic computer vision enhancement, PDF management, annotation, and local vault feature of CamScanner—**strictly without AI, OCR cloud APIs, accounts, ads, or subscriptions.** Everything executes deterministically on-device.

### What's New in v1.3.3
- **New `Clean Book` Filter (`DocumentFilter.cleanBook`):** Tuned for bound textbooks and printed notes — combines halo-free `22×22` edge-aware bilateral background flattening, **tilt-following per-band book-spine gutter whitening** (removes curved binding shadows and facing-page slivers without clipping tilted first letters), and standalone gray-smudge removal.
- **Stroke-Safe Isolated Dust Denoiser (`removePaperSpeckles`):** Automatically runs in `Magic Color`, `Clean Book`, `No Shadow`, and `Grayscale` before noise-gated sharpening (`threshold: 14`). Eliminates floating 1–2px paper dust specks while mathematically preserving thin `-`, `=`, `+`, decimal dots, and periods.
- **Refined `Magic Color` Levels:** Upgraded to a `22×22` edge-aware bilateral illumination grid (tracks sharp spine shadows tighter) with gentler `whitePt = 0.91/0.96`, `gamma = 1.18`, and `0.84` whitening knee so faint equations and glare-washed letters remain crisp.

### What's New in v1.3.2
- **Production-Grade Paper Edge Detection (Real-Photo Tuned):** Added inside-vs-outside paper contrast validation in `_scoreQuad` so interior ruled lines and table borders can never chop off the bottom of a page, allowed border-touching full-frame documents (`area ≤ 99.6%`) instead of rejecting them, and added a **Theil-Sen + trimmed least-squares border-ray line-fit strategy** that handles close-up sheets and ignores thumbs/fingers holding one side.
- **Safe `fullCorners` Fallback:** When no distinct border exists, ScanVault keeps the full frame (`0..1`) instead of blindly slicing 6% off every margin.
- **Halo-Free Tile-Percentile `Magic Color`, `Shadow Removal`, `Grayscale` & `B&W`:** Replaced global percentile stretch and box-blur division with a `16×16` tile-percentile local paper background grid + outlier clamping + bilinear upsampling. Eliminates heavy shadows, purple/blue lighting casts, dark halos, and faint back-page bleed-through while keeping black text jet-black and blue/red handwriting vibrant via noise-gated sharpening.
- **Shadow-Proof Auto-Deskew:** `estimateSkewAngle` now normalizes illumination before ink thresholding so half-page shadows never distort skew estimation.

### What's New in v1.3.1
- **Rebuilt Paper Edge Detection Engine:** Grayscale morphological closing erases dense printed text lines before edge/thresholding, paired with a 5-strategy detector (58th-percentile text-erased Canny, RGB border-color distance with MAD noise floor for pale paper on wood/beige desks, Otsu bright-paper, shadow-resistant illumination-normalized Otsu, and border-median contrast).
- **Exact 4-Corner Simplification & Bowtie-Proof Ordering:** Visvalingam-Whyatt minimum-area-loss convex hull reduction guarantees exact 4 corners at any rotation angle, scored by normal-aligned gradient support along all 4 edges (38°–142° angles, 8%–98.5% frame area) with centroid-angle clockwise ordering.
- **iOS/Front-Camera Frame Accuracy & Safe Batch Fallback:** True BGRA8888 RGB luminance extraction, portrait-frame rotation guard, and front-camera horizontal mirroring for live preview; batch auto-detect preserves full pages instead of blindly inset-cropping when no clear border is found.
- **Upgraded `CropScreen` UX:** Adds 4 draggable mid-edge pill bar handles to shift entire edges in parallel and an honest auto-detection status pill (`Edges auto-detected` vs `No clear edge found`).

### What's New in v1.3.0
- **CamScanner-Grade Auto Edge Detection & Capture-to-Crop Flow:** Multi-strategy classic CV detector (Canny + morphological closing, Otsu bright-paper segmentation, and border-median contrast with convexity/angle scoring), EMA-smoothed live viewfinder overlay aligned precisely to `CameraPreview` bounds, and automatic **Capture → Confirm 4-Corner Crop → Warp** flow in Single mode.
- **N-Up PDF Layout (`1-up`, `2-up`, `4-up`, `6-up`):** Pack multiple pages per sheet with optional thin cut-guide borders.
- **Bordered Status & Date Stamps:** One-tap `PAID`, `APPROVED`, `CONFIDENTIAL`, `COPY`, `RECEIVED`, `DRAFT`, `URGENT`, and dynamic today's date stamps.
- **Printable Note Page Templates:** Insert crisp A4 Blank, Ruled, Grid, or Dotted sheets into any document or create a new notebook from Tools.
- **Auto-Empty Trash & PDF Metadata:** Configurable trash retention (Never / 7 / 15 / 30 days) with countdown labels, plus optional Author, Subject, and Keywords metadata on exported PDFs.

### What's New in v1.2.0
- **No Shadow Filter (`DocumentFilter.shadowRemoval`):** O(W×H) integral-image illumination-division filter that removes harsh phone shadows while keeping paper crisp.
- **One-Tap Classic Auto-Deskew:** Horizontal projection-profile variance maximization over `-12°..+12°` straightens tilted text lines automatically.
- **In-App PDF Preview:** Pinch-zoom paginated PDF preview screen (`PdfPreviewScreen`) before printing or sharing.
- **PIN Lockout Protection:** Exponential cooldown lockout (30s → 5 min) after 5 consecutive failed PIN attempts.
- **CI Reliability:** GitHub Actions build workflow now uses Google's official Maven Central GCS mirror to prevent HTTP 429 failures.

### What's New in v1.1.0
- **Live Camera Edge-Detection Overlay & Stability Auto-Shutter:** Streams throttled YUV/BGRA preview frames to the pure-Dart Canny/quad detector off the UI thread, renders a glowing teal page contour live, and auto-captures once corners stay steady.
- **Non-Destructive Annotation Layer, Solid Black/White Redaction & Undo/Redo:** Markup editor opens on a clean base layer so old strokes/signatures stay movable and removable; adds dragged opaque redaction rectangles (`Blackout`), full Undo/Redo stacks, and a press-and-hold **Before / After** compare toggle.
- **Target File-Size PDF Compressor:** Locally binary-searches JPEG quality and resolution tiers to meet strict portal upload limits (`≤ 200 KB`, `≤ 500 KB`, `≤ 1 MB`, `≤ 2 MB`).
- **Hardened Security & Custom Launcher Icon:** Android `FLAG_SECURE` screenshot/recents blocking in the Private Vault and App Lock screen, optional **AES-256-GCM + PBKDF2-HMAC-SHA256** encrypted offline backups (`.svbak`), and custom adaptive launcher icons for Android & iOS.

---

## Features

### Camera & Scanning Modes
- **Single & Batch Scan Mode:** Capture a single document or continuously scan multi-page packets with a live thumbnail counter.
- **ID Card / Passport Mode:** Guided Front & Back overlay that automatically stitches both sides onto a crisp printable **A4** page.
- **Book Mode:** Center-spine alignment overlay with interactive split-line preview that cleanly splits 2-page spreads into sequential pages.
- **QR Code & Barcode Scanner:** Offline scanner (URL, Wi-Fi, Contact/vCard, Text) with copy/open actions and local scan history, plus a built-in **QR Code Generator** (save PNG / share).
- **Multi-Source Import:** Import multiple photos from Gallery or import existing `.pdf` files directly into your offline library via native PDF rasterization.
- **Camera Controls:** Flash cycle (Auto / On / Off / Torch), 3×3 alignment grid, resolution selector (480p / 720p / 1080p / MAX), camera flip, and Auto/Manual shutter toggle.

### Classic Computer Vision & Image Processing (Zero AI)
- **Automatic Edge Detection & Perspective Crop:** Pure-Dart classic CV pipeline implemented off the UI thread (`Isolate.run`):
  1. Grayscale conversion + 5×5 Gaussian blur
  2. **Canny edge detection** (Sobel gradients + Non-Maximum Suppression + adaptive double-threshold hysteresis)
  3. 3×3 morphological dilation & largest connected-component extraction
  4. **Andrew's monotone chain convex hull** + **Douglas-Peucker** quadrilateral approximation
  5. Exact 3×3 projective **homography solver** (Gaussian elimination with partial pivoting) + bilinear inverse perspective warp
- **Interactive 4-Corner Crop:** Draggable handles paired with a live **magnifying loupe** and crosshair for pixel-accurate corner placement.
- **Classic Document Filters:**
  - `Original`
  - `Lighten`
  - `Magic Color` (percentile white-balance stretch + contrast S-curve + saturation boost + unsharp mask)
  - `Grayscale`
  - `B&W` (**Bradley-Roth integral-image adaptive thresholding** in $O(W \times H)$ time)
  - `Eco` (ink-saving high-contrast whitening)
  - **"Apply Filter to All Pages"** batch action
- **Manual Adjustments:** Sliders for Brightness, Contrast, Sharpness, 90° left/right rotation, and fine-tuning **Deskew** (-15° to +15°).

### Editing, Annotations & Page Management
- **E-Signatures:** Draw signatures with custom pen color and stroke thickness, store reusable transparent PNGs locally, and place/resize/rotate them on any page.
- **Custom Watermarks:** Single or tiled text watermarks with customizable text, color, font size, opacity, and rotation angle.
- **Markup & Redaction:** Freehand pen, translucent highlighter, draggable/rotatable text boxes, and a **pixel-level mosaic redaction brush** to permanently obscure sensitive info.
- **Page Manager & Setup:** Drag-and-drop reordering, add pages from camera/gallery, duplicate/delete pages, and per-document page setup (**A4, Letter, Legal, Business Card, Auto-Fit**, portrait/landscape, custom margins, and page numbering).

### PDF & Export Tools
- **Export as PDF:** Multi-page PDF generation with selectable quality (`Original`, `High`, `Medium`, `Low / Email`).
- **PDF Password Protection:** Offline **ISO 32000-1 V2/R3 (128-bit RC4)** encryption implemented directly in Dart via `ScanVaultPdfEncryption`.
- **Merge & Split PDFs:** Drag-and-drop document merger and range-based page splitter (e.g. `1-3, 5`).
- **Export as Images:** Save individual pages as JPG/PNG to gallery, or stitch all pages vertically into one **Long Image**.
- **Print & Share:** Direct system printing (`printing`) and native share sheet (`share_plus`).

### Library, Security & Offline Backup
- **Library Organization:** Grid/List toggle, Search by name or tag, Sort (Date modified, Date created, Name, Size), nested **Folders & Subfolders**, custom **Tags**, and multi-select batch actions (Move, Copy, Merge, Share, Trash).
- **Trash / Recycle Bin:** Soft-delete with Restore, Permanent Delete, and Empty Trash.
- **Security & Privacy:** App-level lock and **Private Vault** folder gated by salted SHA-256 PIN + Biometrics (Fingerprint / Face ID via `local_auth`).
- **Offline ZIP Backup & Restore:** Archive the entire SQLite database and media files into a single `.zip` file and restore anytime.

---

## Architecture

Feature-first clean structure under `lib/`:

```text
lib/
├── main.dart
├── app.dart
├── core/
│   ├── database/          # SQLite schema & CRUD (sqflite)
│   ├── image_processing/  # Canny edge detection, homography warp, filters, stitcher, annotation baker
│   ├── models/            # Document, Page, Folder, Annotation, Watermark, PageSetup, Signature, QR
│   ├── providers/         # Riverpod 3 Notifier state management
│   ├── storage/           # Local app documents directory manager
│   └── theme/             # Material 3 Light & Dark themes
└── features/
    ├── scanner/           # Camera UI, Single/Batch/ID/Book modes, Import, QR Scanner & Generator
    ├── editor/            # Crop + magnifying loupe, Page Editor, Annotations, E-Signature, Watermark, Page Setup
    ├── pdf_tools/         # ISO 32000-1 PDF encryption, Export/Print/Share, Merge & Split
    ├── library/           # HomeShell, Library (Grid/List/Folders/Tags), Trash, Settings
    └── security/          # Salted SHA-256 PIN, local_auth Biometrics, Private Vault, ZIP Backup/Restore
```

---

## Getting Started

### Prerequisites
- Flutter SDK `>= 3.24` (tested & verified on **Flutter 3.50.0 / Dart 3.14.0**)
- Android Studio / Xcode with platform SDKs configured
- Android `minSdk = 23` (pre-configured in `android/app/build.gradle.kts`)

### Install Dependencies & Verify
```bash
flutter pub get
flutter analyze
flutter test
```

### Build Release Binaries
```bash
# Android APK
flutter build apk --release

# Android App Bundle (Play Store)
flutter build appbundle --release

# iOS (macOS required)
flutter build ios --release
```

### Permissions Configured
- **Android (`android/app/src/main/AndroidManifest.xml`):** `CAMERA`, `READ_MEDIA_IMAGES`, `READ_EXTERNAL_STORAGE` (≤32), `WRITE_EXTERNAL_STORAGE` (≤29), `USE_BIOMETRIC`, `USE_FINGERPRINT`, and HTTP/HTTPS `<queries>`. `MainActivity` extends `FlutterFragmentActivity` for `local_auth`.
- **iOS (`ios/Runner/Info.plist`):** `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`, `NSFaceIDUsageDescription`, `UIFileSharingEnabled`, and `LSSupportsOpeningDocumentsInPlace`.

---

## Privacy Guarantee
ScanVault does **not** include any analytics SDKs, ad networks, AI inference endpoints, or cloud sync backends. Zero data leaves your device unless you explicitly choose to share or export a file.

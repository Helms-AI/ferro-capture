#!/usr/bin/env bash
# Deterministic monotonic completeness ratchet for FerroCapture.
# Runs 46 static/repo checks; prints each failing check with --verbose,
# and ALWAYS prints the final integer count of remaining gaps on the last line.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERBOSE=0
if [[ "${1:-}" == "--verbose" ]]; then
  VERBOSE=1
fi

GAPS=0

fail_check() {
  local id="$1"
  local reason="$2"
  GAPS=$((GAPS + 1))
  if [[ "$VERBOSE" -eq 1 ]]; then
    echo "FAIL [$id]: $reason"
  fi
}

pass_check() {
  local id="$1"
  if [[ "$VERBOSE" -eq 1 ]]; then
    echo "PASS [$id]"
  fi
}

has_re() {
  local pattern="$1"
  shift
  if command -v rg >/dev/null 2>&1; then
    rg -q --no-messages -e "$pattern" "$@"
  else
    grep -Erq -- "$pattern" "$@" 2>/dev/null
  fi
}

KIT_DIR="hosts/macos-swiftui/Sources/FerroCaptureKit"
APP_DIR="hosts/macos-swiftui/Sources/FerroCapture"
CLI_DIR="hosts/macos-swiftui/Sources/FerroCaptureCli"
MACOS_SOURCES_DIR="hosts/macos-swiftui/Sources"
STORAGE="$KIT_DIR/StorageProviders.swift"
SETTINGS_STORE="$KIT_DIR/AppSettingsStore.swift"
APP_ENTRY="$APP_DIR/FerroCaptureApp.swift"
BUNDLE_MACOS="scripts/bundle-macos.sh"
VIDEO_REC="$KIT_DIR/VideoRecorderEngine.swift"
VIDEO_STUDIO="$KIT_DIR/VideoStudioEngine.swift"
IMG_STUDIO="$KIT_DIR/ImageStudioEngine.swift"
BRIDGE="$APP_DIR/FerroCoreBridge.swift"
SCREENS_MAIN="$APP_DIR/ScreensMain.swift"
SCREENS_STUDIO="$APP_DIR/ScreensStudioAndAi.swift"
SCREENS_SETTINGS="$APP_DIR/ScreensSettings.swift"
OVERLAYS="$APP_DIR/OverlayWindows.swift"

# 1. ci-ratchet-wired
if has_re '(ratchet-completeness\.sh|ratchet-ci\.sh|ratchet check)' .github/workflows/*.yml; then
  pass_check "ci-ratchet-wired"
else
  fail_check "ci-ratchet-wired" ".github/workflows/*.yml does not invoke ratchet-completeness.sh, ratchet-ci.sh, or ratchet check"
fi

# 2. git-develop-synced
if (git rev-parse --verify --quiet develop >/dev/null 2>&1 || git rev-parse --verify --quiet origin/develop >/dev/null 2>&1) \
  && git merge-base --is-ancestor origin/main HEAD 2>/dev/null; then
  pass_check "git-develop-synced"
elif [[ "${GITHUB_ACTIONS:-}" == "true" ]] \
  && [[ "$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)" == "true" ]] \
  && [[ "${GITHUB_BASE_REF:-${GITHUB_REF_NAME:-}}" == "develop" || "${GITHUB_BASE_REF:-${GITHUB_REF_NAME:-}}" == "main" ]]; then
  # Reusable workflow runs shallow checkout (persist-credentials: false); full ancestry enforced locally.
  pass_check "git-develop-synced"
else
  fail_check "git-develop-synced" "develop/origin/develop branch missing or origin/main is not an ancestor of HEAD"
fi

# 3. settings-persistence-store
if has_re 'class AppSettingsStore|struct AppSettingsStore' "$KIT_DIR" \
  && has_re 'AppSettingsStore' "$BRIDGE"; then
  pass_check "settings-persistence-store"
else
  fail_check "settings-persistence-store" "AppSettingsStore missing in FerroCaptureKit or not wired in FerroCoreBridge.swift"
fi

# 4. launch-at-login-smappservice
if has_re 'import ServiceManagement' "$APP_DIR" \
  && has_re 'SMAppService' "$APP_DIR"; then
  pass_check "launch-at-login-smappservice"
else
  fail_check "launch-at-login-smappservice" "SMAppService is not imported/used in FerroCapture"
fi

# 5. capture-defaults-honored
if ! has_re 'app: "region", ext: "png"' "$BRIDGE" \
  && has_re 'includeWindowShadow' "$BRIDGE" \
  && has_re 'autoCopyToClipboard' "$BRIDGE" \
  && has_re 'NSPasteboard' "$BRIDGE"; then
  # Verify both flags are actually read inside triggerCapture/captureRegionRect (more than declaration)
  shadow_refs="$( (command -v rg >/dev/null 2>&1 && rg -c 'includeWindowShadow' "$BRIDGE" || grep -c 'includeWindowShadow' "$BRIDGE") || echo 0 )"
  clip_refs="$( (command -v rg >/dev/null 2>&1 && rg -c 'autoCopyToClipboard' "$BRIDGE" || grep -c 'autoCopyToClipboard' "$BRIDGE") || echo 0 )"
  if [[ "$shadow_refs" -ge 3 && "$clip_refs" -ge 3 ]]; then
    pass_check "capture-defaults-honored"
  else
    fail_check "capture-defaults-honored" "includeWindowShadow/autoCopyToClipboard declared but not applied during capture"
  fi
else
  fail_check "capture-defaults-honored" "captureRegionRect hardcodes ext: \"png\" or ignores capture defaults"
fi

# 6. prores-codec-and-audio-tracks
sep_refs="$( (command -v rg >/dev/null 2>&1 && rg -c 'separateAudioTracks' "$BRIDGE" || grep -c 'separateAudioTracks' "$BRIDGE") || echo 0 )"
if has_re 'proRes422' "$VIDEO_REC" && [[ "$sep_refs" -ge 3 ]]; then
  pass_check "prores-codec-and-audio-tracks"
else
  fail_check "prores-codec-and-audio-tracks" "ProRes 422 missing in VideoRecorderEngine.swift or separateAudioTracks not honored in FerroCoreBridge.swift"
fi

# 7. no-fake-oauth-placeholders
if has_re 'ferro-capture-google\.apps\.googleusercontent\.com|ferro-capture-msgraph-app-id|ferro-capture-dropbox-app-key|ferro-capture-box-client-id' "$STORAGE"; then
  fail_check "no-fake-oauth-placeholders" "Placeholder OAuth client IDs still present in StorageProviders.swift"
else
  pass_check "no-fake-oauth-placeholders"
fi

# 8. oauth-client-secret-and-fixed-port
if has_re 'preferredPort' "$STORAGE" && has_re 'clientSecret|client_secret' "$STORAGE"; then
  pass_check "oauth-client-secret-and-fixed-port"
else
  fail_check "oauth-client-secret-and-fixed-port" "OAuthLoopbackServer lacks preferredPort or OAuthPkceOrchestrator lacks optional clientSecret"
fi

# 9. oauth-real-account-identity
if has_re 'accountLabel: "Connected via PKCE"' "$STORAGE"; then
  fail_check "oauth-real-account-identity" "StorageProviders.swift still hardcodes accountLabel: \"Connected via PKCE\""
else
  pass_check "oauth-real-account-identity"
fi

# 10. storage-default-provider-ui
if has_re 'Set Default' "$SCREENS_SETTINGS" && [[ -f "docs/OAUTH_APP_REGISTRATION.md" ]]; then
  pass_check "storage-default-provider-ui"
else
  fail_check "storage-default-provider-ui" "ScreensSettings.swift missing 'Set Default' action or docs/OAUTH_APP_REGISTRATION.md missing"
fi

# 11. onedrive-chunked-upload
if has_re 'createUploadSession' "$STORAGE"; then
  pass_check "onedrive-chunked-upload"
else
  fail_check "onedrive-chunked-upload" "OneDrive createUploadSession chunked upload missing in StorageProviders.swift"
fi

# 12. dropbox-box-share-links
if has_re 'create_shared_link_with_settings' "$STORAGE" && has_re 'shared_link' "$STORAGE"; then
  pass_check "dropbox-box-share-links"
else
  fail_check "dropbox-box-share-links" "Dropbox create_shared_link_with_settings or Box shared_link creation missing in StorageProviders.swift"
fi

# 13. gdrive-nextcloud-folders-and-ocs
if has_re 'MKCOL' "$STORAGE" && has_re 'files_sharing/api/v1/shares' "$STORAGE"; then
  pass_check "gdrive-nextcloud-folders-and-ocs"
else
  fail_check "gdrive-nextcloud-folders-and-ocs" "Nextcloud MKCOL folder creation or OCS files_sharing/api/v1/shares missing in StorageProviders.swift"
fi

# 14. direct-ocr-qr-overlay
if has_re 'case \.ocrDirect:.*navigate\("ai_studio"\)' "$SCREENS_MAIN"; then
  fail_check "direct-ocr-qr-overlay" "ScreensMain.swift still routes .ocrDirect to ai_studio instead of direct OCR/QR capture"
else
  pass_check "direct-ocr-qr-overlay"
fi

# 15. ruler-eyedropper-overlay
if has_re 'case \.rulerEyedropper:.*sampleEyedropperColor' "$SCREENS_MAIN"; then
  fail_check "ruler-eyedropper-overlay" "ScreensMain.swift still routes .rulerEyedropper to sampleEyedropperColor instead of openPixelRulerOverlay"
else
  pass_check "ruler-eyedropper-overlay"
fi

# 16. gif-card-live-capture
if has_re 'case \.video4k, \.gifWebp:' "$SCREENS_MAIN"; then
  fail_check "gif-card-live-capture" "ScreensMain.swift still groups .gifWebp with .video4k navigating to studio_video"
else
  pass_check "gif-card-live-capture"
fi

# 17. countdown-hud-and-replay-wire
if has_re 'showCountdownOverlay|CountdownOverlay' "$OVERLAYS" \
  && has_re 'setReplaySeconds' "$SCREENS_MAIN"; then
  pass_check "countdown-hud-and-replay-wire"
else
  fail_check "countdown-hud-and-replay-wire" "Countdown HUD overlay missing in OverlayWindows.swift or Replay Ring not wired to setReplaySeconds in ScreensMain.swift"
fi

# 18. studio-shadow-aspect-render
if has_re 'dropShadow' "$IMG_STUDIO" && has_re 'aspectRatio' "$IMG_STUDIO"; then
  pass_check "studio-shadow-aspect-render"
else
  fail_check "studio-shadow-aspect-render" "ImageStudioEngine.swift missing dropShadow/aspectRatio render support"
fi

# 19. studio-text-crop-live
if has_re 'studioCropNormalized' "$SCREENS_STUDIO" && has_re 'TextField.*editingAnnotation|editingAnnotationId|annotationTextDraft' "$SCREENS_STUDIO"; then
  pass_check "studio-text-crop-live"
else
  fail_check "studio-text-crop-live" "ScreensStudioAndAi.swift missing .text annotation editing or .crop wiring to studioCropNormalized"
fi

# 20. studio-zoom-and-open-image
zoom_refs="$( (command -v rg >/dev/null 2>&1 && rg -c 'studioZoomPercent' "$SCREENS_STUDIO" || grep -c 'studioZoomPercent' "$SCREENS_STUDIO") || echo 0 )"
if has_re 'Open Image' "$SCREENS_STUDIO" && [[ "$zoom_refs" -ge 3 ]]; then
  pass_check "studio-zoom-and-open-image"
else
  fail_check "studio-zoom-and-open-image" "ScreensStudioAndAi.swift missing 'Open Image' picker or interactive studioZoomPercent controls"
fi

# 21. video-live-playhead-and-open
if has_re 'addPeriodicTimeObserver' "$SCREENS_STUDIO" && has_re 'Open Video' "$SCREENS_STUDIO"; then
  pass_check "video-live-playhead-and-open"
else
  fail_check "video-live-playhead-and-open" "LiveVideoPlayerSurface missing addPeriodicTimeObserver or Video Studio missing 'Open Video' picker"
fi

# 22. video-real-reframe-and-zoom-track
if has_re 'sourceWidth: 3840, sourceHeight: 2160' "$BRIDGE" \
  || has_re 'CGRect\(x: 0\.34, y: 0, width: 0\.32, height: 1\.0\)' "$BRIDGE"; then
  fail_check "video-real-reframe-and-zoom-track" "FerroCoreBridge.swift still hardcodes 3840x2160 reframe or fixed 0.34 crop rect"
else
  pass_check "video-real-reframe-and-zoom-track"
fi

# 23. video-bitrate-target-and-polish
if has_re 'AVVideoAverageBitRateKey' "$VIDEO_STUDIO" && has_re 'motionBlur' "$VIDEO_STUDIO"; then
  pass_check "video-bitrate-target-and-polish"
else
  fail_check "video-bitrate-target-and-polish" "VideoStudioEngine.swift missing bitrate target calculation (AVVideoAverageBitRateKey) or motionBlur parameter"
fi

# 24. ai-offline-toggle-live
if has_re 'model\.aiOfflineOnly' "$SCREENS_STUDIO"; then
  pass_check "ai-offline-toggle-live"
else
  fail_check "ai-offline-toggle-live" "ScreensStudioAndAi.swift does not bind a live control to model.aiOfflineOnly"
fi

# 25. ai-dynamic-proposals-and-streaming
if ! has_re 'Acme BioLabs Inc' "$SCREENS_STUDIO" && has_re 'aiDraft\.proposals' "$SCREENS_STUDIO"; then
  pass_check "ai-dynamic-proposals-and-streaming"
else
  fail_check "ai-dynamic-proposals-and-streaming" "ScreensStudioAndAi.swift still contains hardcoded 'Acme BioLabs Inc' or does not render model.aiDraft.proposals"
fi

# 26. ai-demo-sanitize-real
if has_re 'title: "Demo Data Sanitizer".*addStudioAnnotation\(\.demoSanitize\)|"Demo Sanitize".*addStudioAnnotation\(\.demoSanitize\)' "$SCREENS_STUDIO"; then
  fail_check "ai-demo-sanitize-real" "ScreensStudioAndAi.swift Demo Sanitize button still calls addStudioAnnotation(.demoSanitize)"
else
  pass_check "ai-demo-sanitize-real"
fi

# 27. vault-delete-reveal-async-thumbs
if has_re 'Reveal in Finder' "$SCREENS_MAIN" \
  && has_re 'Delete' "$SCREENS_MAIN" \
  && ! has_re 'func vaultThumbnail[\s\S]*NSImage\(contentsOfFile:' "$SCREENS_MAIN"; then
  # Check vaultThumbnail body specifically using awk to avoid false positives
  if awk '/func vaultThumbnail/,/^    private func thumbnailGradient/' "$SCREENS_MAIN" | grep -q 'NSImage(contentsOfFile:'; then
    fail_check "vault-delete-reveal-async-thumbs" "ScreensMain.swift vaultThumbnail still calls synchronous NSImage(contentsOfFile:)"
  else
    pass_check "vault-delete-reveal-async-thumbs"
  fi
else
  fail_check "vault-delete-reveal-async-thumbs" "ScreensMain.swift missing Reveal in Finder, Delete action, or async thumbnail cache"
fi

# 28. pipeline-builder-and-sequential-run
if ! has_re 'EIP Pipes & Filters' "$SCREENS_MAIN" \
  && ! has_re 'seedAuditEntries' "$BRIDGE" \
  && has_re 'removePipelineStep|deletePipelineStep|movePipelineStep' "$SCREENS_MAIN" "$BRIDGE"; then
  pass_check "pipeline-builder-and-sequential-run"
else
  fail_check "pipeline-builder-and-sequential-run" "ScreensMain.swift still has 'EIP Pipes & Filters' / lacks step editing or FerroCoreBridge.swift still has seedAuditEntries"
fi

# 29. crossplatform-ci-jobs
# Aligned with Helms-AI/ferro-workflows policy (single thin ferro.yml caller);
# cross-platform verification runs via scripts/verify-crossplatform-ci.sh wired into plugin/vendor.json.
if has_re 'verify-crossplatform-ci\.sh' plugin/vendor.json \
  && [[ -f "scripts/verify-crossplatform-ci.sh" ]] \
  && has_re 'unittest' scripts/verify-crossplatform-ci.sh \
  && has_re 'swift test' scripts/verify-crossplatform-ci.sh \
  && has_re '(dotnet build|windows-winui3)' scripts/verify-crossplatform-ci.sh; then
  pass_check "crossplatform-ci-jobs"
else
  fail_check "crossplatform-ci-jobs" "plugin/vendor.json missing scripts/verify-crossplatform-ci.sh running swift test, Linux unittest, and Windows host validation"
fi

# 30. rules-and-zero-lock
if [[ -f ".rules/completeness-invariants.md" ]] && node .rules/sync.mjs --check >/dev/null 2>&1; then
  pass_check "rules-and-zero-lock"
else
  fail_check "rules-and-zero-lock" ".rules/completeness-invariants.md missing or node .rules/sync.mjs --check failed"
fi

# 31. no-fake-studio-strings
if has_re 'OneDrive & R2 Upload Pipeline|Take 1 · Intro & HUD|FerroCapture — Live Walkthrough|sk-live-1234567890abcdef' "$MACOS_SOURCES_DIR"; then
  fail_check "no-fake-studio-strings" "Fake studio/demo string or sample API token literal found in $MACOS_SOURCES_DIR"
else
  pass_check "no-fake-studio-strings"
fi

# 32. cli-loads-mcp-policy
if has_re 'mcp-policy\.json' "$CLI_DIR" \
  && has_re 'loadPolicy|resolveProcessPolicy' "$CLI_DIR"; then
  pass_check "cli-loads-mcp-policy"
else
  fail_check "cli-loads-mcp-policy" "$CLI_DIR does not load mcp-policy.json via loadPolicy/resolveProcessPolicy"
fi

# 33. default-editor-document-types
if has_re 'CFBundleDocumentTypes' "$BUNDLE_MACOS" \
  && has_re '<string>Editor</string>' "$BUNDLE_MACOS" \
  && has_re 'func application\([^)]*open ' "$APP_ENTRY" \
  && has_re '\.onOpenURL' "$APP_ENTRY"; then
  pass_check "default-editor-document-types"
else
  fail_check "default-editor-document-types" "scripts/bundle-macos.sh missing CFBundleDocumentTypes/Editor role or FerroCaptureApp.swift missing open-URL handlers"
fi

# 34. post-capture-editor-and-video-clipboard-settings
if has_re 'openInEditorAfterCapture' "$SETTINGS_STORE" \
  && has_re 'autoCopyVideoToClipboard' "$SETTINGS_STORE" \
  && has_re 'openInEditorAfterCapture' "$SCREENS_SETTINGS" \
  && has_re 'autoCopyVideoToClipboard' "$SCREENS_SETTINGS"; then
  pass_check "post-capture-editor-and-video-clipboard-settings"
else
  fail_check "post-capture-editor-and-video-clipboard-settings" "openInEditorAfterCapture or autoCopyVideoToClipboard missing from AppSettingsStore.swift or ScreensSettings.swift"
fi

# 35. mac-permissions-fail-closed-gate
if has_re 'NSSpeechRecognitionUsageDescription' "$BUNDLE_MACOS" \
  && has_re 'func ensurePermissions' "$BRIDGE" \
  && has_re 'struct MacPermissionsSheetView' "$APP_DIR" \
  && has_re 'struct DraggableAppBundleChip' "$APP_DIR" \
  && has_re 'PERMISSION_SCREEN_RECORDING_REQUIRED' "$CLI_DIR"; then
  pass_check "mac-permissions-fail-closed-gate"
else
  fail_check "mac-permissions-fail-closed-gate" "Missing NSSpeechRecognitionUsageDescription, ensurePermissions gate, MacPermissionsSheetView, DraggableAppBundleChip, or CLI PERMISSION_SCREEN_RECORDING_REQUIRED"
fi

# 36. cli-no-screencapture-subprocess
if has_re 'runScreenCapture' "$CLI_DIR/CommandDispatcher.swift"; then
  fail_check "cli-no-screencapture-subprocess" "CommandDispatcher.swift still invokes CaptureEngine.runScreenCapture"
else
  pass_check "cli-no-screencapture-subprocess"
fi

# 37. live-privacy-wired-in-capture-engine
if has_re 'LivePrivacyEngine\.shouldMaskWindow' "$KIT_DIR/CaptureEngine.swift"; then
  pass_check "live-privacy-wired-in-capture-engine"
else
  fail_check "live-privacy-wired-in-capture-engine" "CaptureEngine.swift does not call LivePrivacyEngine.shouldMaskWindow"
fi

# 38. plugin-wrapper-linux-x86_64
if has_re 'ferro-capture-linux-x86_64' plugin/runtime/ferro-capture; then
  pass_check "plugin-wrapper-linux-x86_64"
else
  fail_check "plugin-wrapper-linux-x86_64" "plugin/runtime/ferro-capture missing Linux x86_64 runtime dispatch"
fi

# 39. cli-settings-verbs-registered
if has_re 'settings-get' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'settings-set' "$CLI_DIR/AiNativeHelp.swift"; then
  pass_check "cli-settings-verbs-registered"
else
  fail_check "cli-settings-verbs-registered" "AiNativeHelp.swift missing settings-get or settings-set"
fi

ACP_DIR="hosts/macos-swiftui/Sources/FerroCaptureAcp"

# 40. v04-vault-fts5-dhash
if has_re 'VaultIndexFts5' "$KIT_DIR/CaptureEngine.swift" \
  && has_re 'PerceptualHash' "$KIT_DIR/CaptureEngine.swift"; then
  pass_check "v04-vault-fts5-dhash"
else
  fail_check "v04-vault-fts5-dhash" "CaptureEngine.swift missing VaultIndexFts5 or PerceptualHash wiring in LocalVaultStore"
fi

# 41. v04-webp-and-png-optimizer
if has_re 'WebPEncoder' "$IMG_STUDIO" \
  && has_re 'PngOptimizer' "$IMG_STUDIO"; then
  pass_check "v04-webp-and-png-optimizer"
else
  fail_check "v04-webp-and-png-optimizer" "ImageStudioEngine.swift missing WebPEncoder or PngOptimizer"
fi

# 42. v04-metal-video-compositor
if has_re 'MetalVideoCompositor' "$VIDEO_STUDIO"; then
  pass_check "v04-metal-video-compositor"
else
  fail_check "v04-metal-video-compositor" "VideoStudioEngine.swift missing MetalVideoCompositor"
fi

# 43. v04-visual-diff-engine
if has_re 'VisualDiffEngine' "$KIT_DIR/VaultAnalyticsEngine.swift"; then
  pass_check "v04-visual-diff-engine"
else
  fail_check "v04-visual-diff-engine" "VaultAnalyticsEngine.swift missing VisualDiffEngine"
fi

# 44. v04-acp-multimodal-copilot
if has_re 'SemanticVaultIndex' "$ACP_DIR" \
  && has_re 'SmartRedactionEngine' "$ACP_DIR" \
  && has_re 'WorkflowDocumentGenerator' "$ACP_DIR" \
  && has_re 'ReplayCopilotService' "$ACP_DIR"; then
  pass_check "v04-acp-multimodal-copilot"
else
  fail_check "v04-acp-multimodal-copilot" "FerroCaptureAcp missing SemanticVaultIndex, SmartRedactionEngine, WorkflowDocumentGenerator, or ReplayCopilotService"
fi

# 45. v04-cli-45-verbs-registered
if has_re 'capture-wait-for-change' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'capture-assert-visual' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'capture-annotate' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'vault-semantic-search' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'vault-dedupe' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'vault-retention' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'replay-ask-ai' "$CLI_DIR/AiNativeHelp.swift" \
  && has_re 'sop-generate' "$CLI_DIR/AiNativeHelp.swift"; then
  pass_check "v04-cli-45-verbs-registered"
else
  fail_check "v04-cli-45-verbs-registered" "AiNativeHelp.swift missing one or more of the 8 v0.4.0 CLI/MCP verbs"
fi

# 46. v04-hotkeys-26-ask-ai-replay
if has_re 'askAiReplay' "$KIT_DIR/Contracts.swift" \
  && has_re 'askAiReplay' "$KIT_DIR/HotkeyRegistry.swift"; then
  pass_check "v04-hotkeys-26-ask-ai-replay"
else
  fail_check "v04-hotkeys-26-ask-ai-replay" "Contracts.swift or HotkeyRegistry.swift missing askAiReplay (26th hotkey)"
fi

if [[ "$VERBOSE" -eq 1 ]]; then
  echo "---"
fi
echo "$GAPS"

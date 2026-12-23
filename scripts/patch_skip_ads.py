#!/usr/bin/env python3
"""Replace the legacy YouTube Skip Ads detector with a DOM-aware fallback."""
from pathlib import Path
import re
import subprocess
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: patch_skip_ads.py <decoded>/assets/player-bridge.js")

path = Path(sys.argv[1])
if not path.is_file():
    raise SystemExit(f"Missing player bridge asset: {path}")

raw = path.read_bytes()
newline = "\r\n" if b"\r\n" in raw else "\n"
text = raw.decode("utf-8").replace("\r\n", "\n")

old_pattern = re.compile(
    r"    function handleYoutubeAds\(\) \{.*?"
    r"(?=\n\n    function handleVoiceSearchAutoPlay\(\))",
    re.DOTALL,
)
matches = list(old_pattern.finditer(text))
if len(matches) != 1:
    if "installYoutubeAdObserver" in text:
        raise SystemExit("Skip Ads fallback already patched; refusing to patch twice")
    raise SystemExit(f"Expected one legacy handleYoutubeAds block; found {len(matches)}")

replacement = r'''    var mutedAdVideo = null;
    var lastAdSkipButton = null;
    var lastAdSkipAt = 0;
    var lastAdState = false;
    var adDomObserver = null;
    var adMutationTimer = null;
    var adSkipDiagnostics = {active: false, button: '', lastAction: '', lastActionAt: 0};
    window.__YTCarAdSkipState = adSkipDiagnostics;

    function getYoutubePlayer() {
      return document.getElementById('movie_player') ||
        document.querySelector('.html5-video-player, ytm-player, .player-container');
    }

    function isUsableSkipButton(button) {
      if (!button || !button.isConnected || button.disabled ||
          button.getAttribute('aria-disabled') === 'true') return false;
      var style;
      try { style = window.getComputedStyle(button); } catch (e) { return false; }
      if (!style || style.display === 'none' || style.visibility === 'hidden' ||
          Number(style.opacity) === 0) return false;
      try {
        var rect = button.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0;
      } catch (e) { return false; }
    }

    function findYoutubeSkipButton(player) {
      var selectors = [
        '.ytp-ad-skip-button:not([disabled])',
        '.ytp-ad-skip-button-modern:not([disabled])',
        '.ytp-skip-ad-button:not([disabled])',
        '.ytp-ad-skip-button-slot button:not([disabled])',
        '.ytp-ad-skip-button-container button:not([disabled])',
        'ytm-ad-skip-button-renderer button:not([disabled])',
        'ytm-ad-skip-button button:not([disabled])',
        '.ytm-skip-button:not([disabled])',
        'button[aria-label*="Skip ad" i]:not([disabled])',
        'button[aria-label*="Bỏ qua quảng cáo" i]:not([disabled])'
      ];
      var roots = player ? [player, document] : [document];
      for (var r = 0; r < roots.length; r++) {
        for (var s = 0; s < selectors.length; s++) {
          var candidates;
          try { candidates = roots[r].querySelectorAll(selectors[s]); } catch (e) { continue; }
          for (var i = 0; i < candidates.length; i++) {
            if (isUsableSkipButton(candidates[i])) return candidates[i];
          }
        }
      }
      return null;
    }

    function youtubeAdIsActive(player, skipButton) {
      if (skipButton) return true;
      if (!player) return false;
      var classes = player.classList;
      if (classes && (classes.contains('ad-showing') || classes.contains('ad-interrupting'))) return true;
      var markers = player.querySelectorAll(
        '.ytp-ad-player-overlay, .ytp-ad-player-overlay-instream-info, ' +
        '.ytp-ad-preview-container, .ytp-ad-text'
      );
      for (var i = 0; i < markers.length; i++) {
        var marker = markers[i];
        var style;
        try { style = window.getComputedStyle(marker); } catch (e) { continue; }
        if (!style || style.display === 'none' || style.visibility === 'hidden' ||
            Number(style.opacity) === 0) continue;
        try {
          var rect = marker.getBoundingClientRect();
          if (rect.width > 0 && rect.height > 0) return true;
        } catch (e) {}
      }
      return false;
    }

    function restoreYoutubeAdAudio(video) {
      if (!wasAdMuted) return;
      var target = mutedAdVideo || video;
      if (target) {
        try {
          target.muted = false;
          target.defaultMuted = false;
          if (target.paused && !background) {
            var resume = target.play();
            if (resume && resume.catch) resume.catch(function () {});
          }
        } catch (e) {}
      }
      wasAdMuted = false;
      mutedAdVideo = null;
    }

    function handleYoutubeAds() {
      var player = getYoutubePlayer();
      var v = document.querySelector('video');
      var skipButton = findYoutubeSkipButton(player);
      var isAd = youtubeAdIsActive(player, skipButton);
      adSkipDiagnostics.active = isAd;
      adSkipDiagnostics.button = skipButton ?
        (skipButton.className || skipButton.getAttribute('aria-label') || 'skip-button') : '';

      if (isAd) {
        if (!lastAdState) console.info('[YTCar SkipAds] YouTube ad detected');

        if (skipButton && (skipButton !== lastAdSkipButton || Date.now() - lastAdSkipAt >= 1200)) {
          try {
            skipButton.click();
            lastAdSkipButton = skipButton;
            lastAdSkipAt = Date.now();
            adSkipDiagnostics.lastAction = 'click-skip';
            adSkipDiagnostics.lastActionAt = lastAdSkipAt;
            console.info('[YTCar SkipAds] clicked skip control');
          } catch (e) {}
        }

        if (v) {
          if (!v.muted) {
            v.muted = true;
            wasAdMuted = true;
            mutedAdVideo = v;
          }
          // Retain the original seek-to-end fallback only when an ad is
          // positively identified and no usable skip control is present.
          if (!skipButton && Number.isFinite(v.duration) && v.duration > 0.5 &&
              v.duration <= 180 && v.readyState >= 2 && v.currentTime < v.duration - 0.2) {
            try {
              v.currentTime = v.duration - 0.1;
              adSkipDiagnostics.lastAction = 'seek-ad-end';
              adSkipDiagnostics.lastActionAt = Date.now();
            } catch (e) {}
          }
        }
      } else {
        if (lastAdState) {
          console.info('[YTCar SkipAds] YouTube ad ended; restoring audio');
          restoreYoutubeAdAudio(v);
        }
        lastAdSkipButton = null;
      }
      lastAdState = isAd;
    }

    function installYoutubeAdObserver() {
      if (adDomObserver || !document.documentElement || typeof MutationObserver === 'undefined') return;
      adDomObserver = new MutationObserver(function () {
        if (adMutationTimer !== null) return;
        // Coalesce high-volume YouTube DOM changes; the 250 ms poll below
        // remains a second detection path if a mutation is missed.
        adMutationTimer = window.setTimeout(function () {
          adMutationTimer = null;
          handleYoutubeAds();
        }, 120);
      });
      adDomObserver.observe(document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['class', 'aria-label', 'disabled', 'aria-disabled']
      });
    }'''

text = old_pattern.sub(lambda _: replacement, text, count=1)
interval = r'''    setInterval(function () {
      hideOpenAppButtons();
      handleYoutubeAds();'''
interval_new = r'''    installYoutubeAdObserver();
    handleYoutubeAds();
    setInterval(function () {
      hideOpenAppButtons();
      handleYoutubeAds();'''
if text.count(interval) != 1:
    raise SystemExit("Expected one YouTube enhancement interval anchor")
text = text.replace(interval, interval_new, 1)

if "window.__YTCarAdSkipState" not in text or "installYoutubeAdObserver();" not in text:
    raise SystemExit("Skip Ads patch assertions failed")

path.write_bytes(text.replace("\n", newline).encode("utf-8"))
try:
    subprocess.run(["node", "--check", str(path)], check=True, capture_output=True, text=True)
except FileNotFoundError:
    print("Warning: Node.js not available; skipped JavaScript syntax check.")
except subprocess.CalledProcessError as exc:
    raise SystemExit(f"JavaScript syntax check failed:\n{exc.stderr}")

print("Patched YouTube Skip Ads detection, mobile selectors, DOM observer and diagnostics.")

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
    var lastAdDiagnosticAt = 0;
    var adDomObserver = null;
    var adMutationTimer = null;
    var adSkipDiagnostics = {
      active: false, button: '', lastAction: '', lastActionAt: 0,
      lastDetectionAt: 0, lastError: ''
    };
    window.__YTCarAdSkipState = adSkipDiagnostics;

    function getYoutubePlayer() {
      return document.getElementById('movie_player') ||
        document.querySelector('.html5-video-player, ytm-player, .player-container');
    }

    function isVisibleSkipTarget(element) {
      if (!element || !element.isConnected) return false;
      if (element.disabled || element.getAttribute('disabled') !== null ||
          element.getAttribute('aria-disabled') === 'true') return false;
      var current = element;
      while (current && current !== document.documentElement) {
        var style;
        try { style = window.getComputedStyle(current); } catch (e) { return false; }
        if (!style || style.display === 'none' || style.visibility === 'hidden' ||
            Number(style.opacity) === 0 || style.pointerEvents === 'none') return false;
        current = current.parentElement;
      }
      try {
        var rect = element.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0;
      } catch (e) {
        return false;
      }
    }

    function normalizeSkipLabel(value) {
      return String(value || '')
        .replace(/[\u200b-\u200f\u202a-\u202e\ufeff]/g, '')
        .replace(/[›»▸▶►|]+/g, ' ')
        .replace(/\s+/g, ' ')
        .trim()
        .toLocaleLowerCase();
    }

    function hasSkipLabel(element, allowNextLabel) {
      if (!element) return false;
      var labels = [
        element.getAttribute('aria-label'),
        element.getAttribute('title'),
        element.getAttribute('data-tooltip-text'),
        element.getAttribute('data-tooltip-content'),
        element.getAttribute('data-title-no-tooltip'),
        element.innerText,
        element.textContent
      ];
      for (var i = 0; i < labels.length; i++) {
        var label = normalizeSkipLabel(labels[i]);
        if (!label) continue;
        if (/^(bỏ qua|bỏ qua quảng cáo|skip|skip ad|skip ads)(\s|$)/i.test(label)) return true;
        // YouTube has recently tested alternate "Next" copy in the same ad
        // skip position. Only accept it when the player is already in ad state.
        if (allowNextLabel && /^(next|next video|tiếp theo)(\s|$)/i.test(label)) return true;
      }
      return false;
    }

    function getClickableSkipTarget(element) {
      if (!element) return null;
      try {
        var clickable = element.closest(
          'button, [role="button"], tp-yt-paper-button, .ytp-ad-skip-button, ' +
          '.ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-slot, ' +
          '.ytp-ad-skip-button-container, [class*="skip-ad" i], [class*="ad-skip" i]'
        );
        return clickable || element;
      } catch (e) {
        return element;
      }
    }

    function findYoutubeSkipButton(player, adAlreadyActive) {
      var selectors = [
        '.ytp-ad-skip-button-modern',
        '.ytp-skip-ad-button',
        '.ytp-ad-skip-button',
        '.ytp-ad-skip-button-slot',
        '.ytp-ad-skip-button-container',
        '.videoAdUiSkipButton',
        '.ytp-skip-ad',
        'ytm-skip-ad-button-renderer',
        'ytm-ad-skip-button-renderer',
        'ytm-skip-ad-renderer',
        '[class*="skip-ad" i]',
        '[class*="ad-skip" i]',
        '[id*="skip-button" i]',
        '[data-tooltip-content*="skip" i]',
        '[data-title-no-tooltip*="skip" i]',
        '[aria-label*="skip" i]',
        '[aria-label*="bỏ qua" i]'
      ];
      var roots = player ? [player, document] : [document];
      var seen = [];
      for (var r = 0; r < roots.length; r++) {
        for (var s = 0; s < selectors.length; s++) {
          var nodes;
          try { nodes = roots[r].querySelectorAll(selectors[s]); } catch (e) { continue; }
          for (var i = 0; i < nodes.length; i++) {
            var target = getClickableSkipTarget(nodes[i]);
            if (seen.indexOf(target) >= 0) continue;
            seen.push(target);
            if (hasSkipLabel(target, adAlreadyActive) && isVisibleSkipTarget(target)) return target;
            // A known YouTube skip class is sufficient even if the label is icon-only.
            if (isVisibleSkipTarget(target) &&
                target.matches('.ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
                  '.ytp-ad-skip-button, .ytp-ad-skip-button-slot, .ytp-ad-skip-button-container, ' +
                  '.videoAdUiSkipButton, .ytp-skip-ad')) return target;
          }
        }
      }

      // Mobile and localized variants sometimes expose only visible text, not
      // the historical ytp class or an English aria-label. Scan player controls.
      if (player) {
        var controls;
        try {
          controls = player.querySelectorAll('button, [role="button"], [tabindex], tp-yt-paper-button');
        } catch (e) {
          controls = [];
        }
        for (var j = 0; j < controls.length; j++) {
          var candidate = getClickableSkipTarget(controls[j]);
          if (seen.indexOf(candidate) >= 0) continue;
          seen.push(candidate);
          if (hasSkipLabel(candidate, adAlreadyActive) && isVisibleSkipTarget(candidate)) return candidate;
        }
      }
      return null;
    }

    function playerHasAdMarker(player) {
      if (!player) return false;
      var classes = player.classList;
      if (classes && (classes.contains('ad-showing') || classes.contains('ad-interrupting'))) return true;
      var markerSelector = [
        '.ytp-ad-player-overlay',
        '.ytp-ad-player-overlay-instream-info',
        '.ytp-ad-preview-container',
        '.ytp-ad-text',
        '.ytp-ad-simple-ad-badge',
        '.ytp-ad-skip-button-slot',
        '.ytp-ad-skip-button-modern',
        '.videoAdUiSkipButton',
        '.ytp-ad-persistent-progress-bar-container'
      ].join(', ');
      try {
        var markers = player.querySelectorAll(markerSelector);
        for (var i = 0; i < markers.length; i++) {
          if (isVisibleSkipTarget(markers[i])) return true;
        }
      } catch (e) {}
      return false;
    }

    function youtubeAdIsActive(player, skipButton) {
      return !!skipButton || playerHasAdMarker(player);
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

    function clickYoutubeSkipButton(button) {
      if (!button || !isVisibleSkipTarget(button)) return false;
      try {
        if (typeof button.focus === 'function') button.focus();
        if (typeof button.click === 'function') {
          button.click();
        } else {
          button.dispatchEvent(new MouseEvent('click', {
            bubbles: true, cancelable: true, view: window
          }));
        }
        return true;
      } catch (error) {
        adSkipDiagnostics.lastError = String(error && error.message || error);
        console.warn('[YTCar SkipAds] skip click failed', error);
        return false;
      }
    }

    function handleYoutubeAds() {
      var player = getYoutubePlayer();
      var v = document.querySelector('video.html5-main-video, video');
      var adAlreadyActive = playerHasAdMarker(player);
      var skipButton = findYoutubeSkipButton(player, adAlreadyActive);
      var isAd = youtubeAdIsActive(player, skipButton);
      var now = Date.now();

      adSkipDiagnostics.active = isAd;
      adSkipDiagnostics.button = skipButton ?
        (skipButton.getAttribute('aria-label') || skipButton.innerText ||
          skipButton.textContent || skipButton.className || 'skip-button') : '';
      adSkipDiagnostics.lastDetectionAt = now;
      if (document.documentElement) {
        document.documentElement.setAttribute('data-ytcar-ad-active', isAd ? '1' : '0');
        document.documentElement.setAttribute('data-ytcar-skip-button',
          skipButton ? normalizeSkipLabel(adSkipDiagnostics.button).slice(0, 48) : '');
      }

      if (isAd) {
        if (!lastAdState) console.info('[YTCar SkipAds] YouTube ad detected');

        if (skipButton && (skipButton !== lastAdSkipButton || now - lastAdSkipAt >= 850)) {
          if (clickYoutubeSkipButton(skipButton)) {
            lastAdSkipButton = skipButton;
            lastAdSkipAt = now;
            adSkipDiagnostics.lastAction = 'click-skip';
            adSkipDiagnostics.lastActionAt = now;
            console.info('[YTCar SkipAds] clicked skip control:', adSkipDiagnostics.button);
          }
        } else if (!skipButton && now - lastAdDiagnosticAt >= 3000) {
          lastAdDiagnosticAt = now;
          console.info('[YTCar SkipAds] ad active; waiting for enabled skip control');
        }

        if (v) {
          if (!v.muted) {
            v.muted = true;
            wasAdMuted = true;
            mutedAdVideo = v;
          }
          // Never seek the main video. Seek-to-end is only retained for a
          // positively identified ad video when no skip control exists.
          if (!skipButton && v.classList.contains('ad-showing') &&
              Number.isFinite(v.duration) && v.duration > 0.5 &&
              v.duration <= 180 && v.readyState >= 2 &&
              v.currentTime < v.duration - 0.2) {
            try {
              v.currentTime = v.duration - 0.1;
              adSkipDiagnostics.lastAction = 'seek-ad-end';
              adSkipDiagnostics.lastActionAt = now;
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
        adMutationTimer = window.setTimeout(function () {
          adMutationTimer = null;
          handleYoutubeAds();
        }, 100);
      });
      adDomObserver.observe(document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['class', 'aria-label', 'disabled', 'aria-disabled', 'data-tooltip-content']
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

// [INPUT]: Volair 专用标签页中的 Antigravity 官网 DOM。
// [OUTPUT]: 登录邮箱、额度面板状态、四项额度及刷新完成信号。
// [POS]: AntigravityWebQuotaClient 使用的限域网页操作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
extension AntigravityWebQuotaClient {
    /// 仅用于新建己方专用标签页初始等待阶段：只返回安全标识，不输出任何非官方 URL 或查询参数。
    static let probeOriginScript: String = #"""
        (() => {
          if (location.origin === "https://antigravity.google.com") return "OFFICIAL";
          const proto = String(location.protocol || "");
          if (location.href === "about:blank" || proto === "chrome-extension:" || proto === "chrome:") {
            return "TRANSIENT";
          }
          return "OTHER";
        })()
        """#

    static let inspectScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") {
            return JSON.stringify({
              url: "",
              wrongOrigin: true,
              accountAriaLabel: null,
              hasOnboardingNext: false,
              hasDialog: false,
              hasModelsHeading: false,
              hasRefreshButton: false,
              refreshButtonDisabled: false,
              refreshButtonSpinning: false,
              refreshObserverSawBusy: false,
              refreshObserverSawCleared: false,
              refreshObserverSawRestored: false,
              dialogLines: [],
              pageErrorHint: null
            });
          }
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const norm = (s) => String(s || "").replace(/\s+/g, " ").trim();

          const accEl = Array.from(document.querySelectorAll('a[aria-label^="Google Account:"]')).find((el) => {
            const href = String(el.getAttribute("href") || "");
            return href === "https://accounts.google.com/SignOutOptions"
              || href.startsWith("https://accounts.google.com/SignOutOptions?");
          }) || null;
          const accountAriaLabel = accEl ? accEl.getAttribute("aria-label") : null;

          const dialogs = Array.from(document.querySelectorAll('[role="dialog"]')).filter(isVisible);
          const targetDialog = dialogs.find((d) =>
            d.querySelector('button[aria-label="Refresh quota and credits data"]') ||
            /Models\s*&\s*Usage|Model\s*Quota/i.test(d.innerText || "")
          ) || dialogs[dialogs.length - 1] || null;

          const refreshBtn = targetDialog
            ? targetDialog.querySelector('button[aria-label="Refresh quota and credits data"]')
            : null;
          const hasRefreshButton = Boolean(refreshBtn && isVisible(refreshBtn));
          const refreshButtonDisabled = hasRefreshButton
            ? Boolean(refreshBtn.disabled || refreshBtn.getAttribute("aria-disabled") === "true")
            : false;

          const isSpinning = (btn) => {
            if (!btn) return false;
            if (btn.getAttribute("aria-busy") === "true") return true;
            if (btn.querySelector('[role="progressbar"]')) return true;
            const nodes = [btn, ...Array.from(btn.querySelectorAll("svg, span, div, i"))];
            for (const node of nodes) {
              const cls = typeof node.className === "string" ? node.className : (node.getAttribute("class") || "");
              if (/spin|loading|rotate/i.test(cls)) return true;
              const st = window.getComputedStyle(node);
              if (st && st.animationName && st.animationName !== "none" && st.animationPlayState === "running") {
                return true;
              }
            }
            return false;
          };
          const refreshButtonSpinning = hasRefreshButton ? isSpinning(refreshBtn) : false;

          let dialogLines = [];
          let hasModelsHeading = false;
          if (targetDialog) {
            const rawLines = String(targetDialog.innerText || "")
              .split(/\r?\n/)
              .map(norm)
              .filter(Boolean);
            hasModelsHeading = rawLines.some((l) => /Models\s*&\s*Usage|Model\s*Quota/i.test(l));
            const anchor = rawLines.findIndex((l) => /Models\s*&\s*Usage|Model\s*Quota|Gemini Models|Claude and GPT models/i.test(l));
            const slice = anchor >= 0 ? rawLines.slice(anchor, anchor + 120) : rawLines.slice(0, 120);
            dialogLines = slice.map((l) => l.slice(0, 160));
          }

          const hasSettingsTrigger = Array.from(document.querySelectorAll('button, a, [role="button"]')).some((el) => {
            if (!isVisible(el)) return false;
            const t = norm(el.getAttribute("aria-label") || el.innerText);
            return /^Settings$/i.test(t);
          });
          const hasNextButton = Array.from(document.querySelectorAll('button, [role="button"]')).some((el) => {
            if (!isVisible(el)) return false;
            return /^Next$/i.test(norm(el.innerText));
          });
          const headingText = Array.from(document.querySelectorAll('h1, h2, [role="heading"]'))
            .filter(isVisible)
            .slice(0, 8)
            .map((el) => norm(el.innerText))
            .join(" ");
          const hasOnboardingCue = /Terms\s*&\s*Data\s*Use|Get\s*started|Welcome\s+to\s+Antigravity|what\s+best\s+describes/i.test(headingText);
          const hasOnboardingNext = !targetDialog && !hasSettingsTrigger && (hasNextButton || hasOnboardingCue);

          let pageErrorHint = null;
          if (navigator.onLine === false) {
            pageErrorHint = "offline";
          } else if (/Something went wrong|Unable to load|Failed to load|No internet|You are offline/i.test(headingText)) {
            pageErrorHint = "page_error";
          }

          const obsState = window.__volairQuotaRefreshState || null;
          const refreshObserverSawBusy = Boolean(obsState && obsState.sawBusy);
          const refreshObserverSawCleared = Boolean(obsState && obsState.sawCleared);
          const refreshObserverSawRestored = Boolean(obsState && obsState.sawRestored);

          return JSON.stringify({
            url: String(location.origin + (location.pathname || "/")),
            wrongOrigin: false,
            accountAriaLabel,
            hasOnboardingNext,
            remoteControlOnly: !targetDialog && !hasSettingsTrigger && /Remote Control Instances/i.test(headingText),
            hasDialog: Boolean(targetDialog),
            hasModelsHeading,
            hasRefreshButton,
            refreshButtonDisabled,
            refreshButtonSpinning,
            refreshObserverSawBusy,
            refreshObserverSawCleared,
            refreshObserverSawRestored,
            dialogLines,
            pageErrorHint
          });
        })()
        """#

    static let openSettingsScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") return "WRONG_ORIGIN";
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const norm = (s) => String(s || "").replace(/\s+/g, " ").trim();
          const candidates = Array.from(document.querySelectorAll('button, a, [role="button"], [role="menuitem"]'));
          const target = candidates.find((el) => {
            if (!isVisible(el)) return false;
            const label = norm(el.getAttribute("aria-label"));
            const text = norm(el.innerText);
            return /^Settings$/i.test(label) || /^Settings$/i.test(text);
          });
          if (!target) return "NOT_FOUND";
          target.click();
          return "CLICKED";
        })()
        """#

    static let openModelsTabScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") return "WRONG_ORIGIN";
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const norm = (s) => String(s || "").replace(/\s+/g, " ").trim();
          const dialogs = Array.from(document.querySelectorAll('[role="dialog"]')).filter(isVisible);
          const dialog = dialogs[dialogs.length - 1];
          if (!dialog) return "NO_DIALOG";
          const candidates = Array.from(dialog.querySelectorAll('button, a, [role="tab"], [role="menuitem"], [role="button"]'));
          const target = candidates.find((el) => {
            if (!isVisible(el)) return false;
            const label = norm(el.getAttribute("aria-label"));
            const text = norm(el.innerText);
            return /^Models$/i.test(text) || /^Models$/i.test(label) || /^Models\s*&\s*Usage$/i.test(text);
          });
          if (!target) return "NOT_FOUND";
          target.click();
          return "CLICKED";
        })()
        """#

    /// 点击前在当前 [role="dialog"] 上安装有界 scoped MutationObserver，捕获异步 disabled/spin、读数消失与恢复过程。
    static let clickRefreshScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") {
            return JSON.stringify({ wrongOrigin: true, clicked: false, disabledNow: false, spinningNow: false });
          }
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const dialogs = Array.from(document.querySelectorAll('[role="dialog"]')).filter(isVisible);
          let targetDialog = null;
          let btn = null;
          for (const d of dialogs) {
            const candidate = d.querySelector('button[aria-label="Refresh quota and credits data"]');
            if (candidate && isVisible(candidate)) { targetDialog = d; btn = candidate; break; }
          }
          if (!targetDialog || !btn) {
            return JSON.stringify({ wrongOrigin: false, clicked: false, disabledNow: false, spinningNow: false });
          }

          if (window.__volairQuotaObserver) {
            try { window.__volairQuotaObserver.disconnect(); } catch (_) {}
            window.__volairQuotaObserver = null;
          }
          if (window.__volairQuotaObserverTimer) {
            clearTimeout(window.__volairQuotaObserverTimer);
            window.__volairQuotaObserverTimer = null;
          }

          const checkBusy = () => {
            const currentBtn = targetDialog.querySelector('button[aria-label="Refresh quota and credits data"]');
            if (!currentBtn) return { disabled: false, spinning: false };
            const disabled = Boolean(currentBtn.disabled || currentBtn.getAttribute("aria-disabled") === "true");
            const nodes = [currentBtn, ...Array.from(currentBtn.querySelectorAll("svg, span, div, i"))];
            const spinning = currentBtn.getAttribute("aria-busy") === "true"
              || Boolean(currentBtn.querySelector('[role="progressbar"]'))
              || nodes.some((n) => {
                const cls = typeof n.className === "string" ? n.className : (n.getAttribute("class") || "");
                if (/spin|loading|rotate/i.test(cls)) return true;
                const st = window.getComputedStyle(n);
                return Boolean(st && st.animationName && st.animationName !== "none" && st.animationPlayState === "running");
              });
            return { disabled, spinning };
          };

          const countPercentLines = () => {
            const lines = String(targetDialog.innerText || "").split(/\r?\n/).map((s) => s.trim());
            let count = 0;
            for (const line of lines) {
              if (/^\d+(?:\.\d+)?%$/.test(line)) count += 1;
            }
            return count;
          };

          const initialPercentCount = countPercentLines();
          const state = { sawBusy: false, sawCleared: false, sawRestored: false };
          window.__volairQuotaRefreshState = state;

          const sample = () => {
            const busy = checkBusy();
            const pctCount = countPercentLines();
            if (busy.disabled || busy.spinning) state.sawBusy = true;
            if (initialPercentCount > 0 && pctCount === 0) state.sawCleared = true;
            if ((state.sawBusy || state.sawCleared) && !busy.disabled && !busy.spinning && pctCount > 0) {
              state.sawRestored = true;
            }
          };

          const observer = new MutationObserver(sample);
          observer.observe(targetDialog, {
            subtree: true,
            childList: true,
            characterData: true,
            attributes: true,
            attributeFilter: ["disabled", "aria-disabled", "aria-busy", "class"]
          });
          window.__volairQuotaObserver = observer;
          window.__volairQuotaObserverTimer = setTimeout(() => {
            if (window.__volairQuotaObserver === observer) {
              try { observer.disconnect(); } catch (_) {}
              window.__volairQuotaObserver = null;
            }
            window.__volairQuotaObserverTimer = null;
          }, 25000);

          btn.click();
          sample();
          const nowBusy = checkBusy();
          return JSON.stringify({
            wrongOrigin: false,
            clicked: true,
            disabledNow: nowBusy.disabled,
            spinningNow: nowBusy.spinning
          });
        })()
        """#

    static let cleanupRefreshObserverScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") return "WRONG_ORIGIN";
          if (window.__volairQuotaObserver) {
            try { window.__volairQuotaObserver.disconnect(); } catch (_) {}
            window.__volairQuotaObserver = null;
          }
          if (window.__volairQuotaObserverTimer) {
            clearTimeout(window.__volairQuotaObserverTimer);
            window.__volairQuotaObserverTimer = null;
          }
          try { delete window.__volairQuotaRefreshState; } catch (_) { window.__volairQuotaRefreshState = null; }
          return "CLEANED";
        })()
        """#
}

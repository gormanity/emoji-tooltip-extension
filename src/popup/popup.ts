import languageNames from "./language-names.json";
// Popup script for Emoji Revealer options

import labels from "./labels.json";
import languageIndex from "../translations/index.json";
import {
  TRANSLATE_MESSAGE,
  type TranslationResult,
  DUPLICATE_STATUS_CHANGED_MESSAGE,
  DUPLICATE_STATUS_REQUEST_MESSAGE,
} from "../runtime-messages";

interface TooltipOptions {
  language: string;
  enabled: boolean;
  showEmoji: boolean;
  showName: boolean;
  showCodePoints: boolean;
  showSkinTone: boolean;
  showInEditableAreas: boolean;
}

const DEFAULT_OPTIONS: TooltipOptions = {
  language: "",
  enabled: true,
  showEmoji: false,
  showName: true,
  showCodePoints: false,
  showSkinTone: true,
  showInEditableAreas: false,
};

// Example with skin tone for preview
const EXAMPLE_EMOJI = "\u{1F44B}\u{1F3FD}"; // 👋🏽
const EXAMPLE_NAME = "waving hand: medium skin tone";

interface DuplicateStatusResponse {
  ok?: boolean;
  data?: {
    duplicateDetected?: boolean;
  };
}

interface RuntimeMessage {
  type?: string;
}

/**
 * Get code points string for an emoji
 */
function getCodePoints(emoji: string): string {
  return [...emoji]
    .map((char) => "U+" + char.codePointAt(0)!.toString(16).toUpperCase())
    .join(" ");
}

/**
 * Strip skin tone suffix from emoji name
 */
function stripSkinTone(name: string): string {
  return name.replace(/: (light|medium-light|medium|medium-dark|dark) skin tone$/, "");
}

/**
 * Format tooltip text based on options
 */
function formatTooltip(
  emoji: string,
  name: string,
  options: TooltipOptions
): string {
  const parts: string[] = [];

  if (options.showEmoji) {
    parts.push(emoji);
  }

  if (options.showName) {
    // Strip skin tone from name if option is disabled
    const displayName = options.showSkinTone ? name : stripSkinTone(name);
    parts.push(displayName);
  }

  if (options.showCodePoints) {
    parts.push(`(${getCodePoints(emoji)})`);
  }

  return parts.join(" ") || name; // Fallback to name if nothing selected
}

/**
 * Update the preview display
 */
let previewId = 0;
async function updatePreview(options: TooltipOptions): Promise<void> {
  const previewEl = document.getElementById("tooltipPreview");
  if (!previewEl) return;
  const id = ++previewId;
  previewEl.textContent = formatTooltip(EXAMPLE_EMOJI, EXAMPLE_NAME, options);
  const language = options.language || chrome.i18n.getUILanguage();
  if (language === "en" || language === "en-US" || !options.showName) return;
  try {
    const keys = [options.showSkinTone ? EXAMPLE_EMOJI : "👋"];
    const result: TranslationResult | null = await chrome.runtime.sendMessage({
      type: TRANSLATE_MESSAGE, language, keys,
    });
    if (id !== previewId) return;
    if (!result) showStatus(strings?.unavailable ?? "Translation unavailable");
    else if (result.names[0]) {
      previewEl.textContent = formatTooltip(EXAMPLE_EMOJI, result.names[0], options);
    }
  } catch {
    if (id === previewId) showStatus(strings?.unavailable ?? "Translation unavailable");
  }
}

const ui = new Intl.Locale(chrome.i18n.getUILanguage().replaceAll("_", "-"));
const uiTag = ui.language === "zh" && ui.maximize().script === "Hant" ? "zh-Hant" : ui.language;
const strings = labels[uiTag as keyof typeof labels];

function localizePopup(): void {
  if (!strings) return;
  document.documentElement.lang = uiTag;
  document.documentElement.dir = uiTag === "ar" ? "rtl" : "ltr";
  document.title = `Emoji Revealer · ${strings.subtitle}`;
  for (const el of document.querySelectorAll<HTMLElement>("[data-label]")) {
    el.textContent = strings[el.dataset.label as keyof typeof strings];
  }
}

function localeFlag(tag: string): string {
  const region = new Intl.Locale(tag).maximize().region;
  if (region === "419") return "🌎";
  if (!region || !/^[A-Z]{2}$/.test(region)) return "🌐";
  const offset = 0x1f1e6 - "A".charCodeAt(0);
  return String.fromCodePoint(offset + region.charCodeAt(0), offset + region.charCodeAt(1));
}

function populateLanguages(): void {
  const select = document.getElementById("language") as HTMLSelectElement;
  select.options[0].text += ` ${localeFlag(ui.baseName)}`;
  const labels = new Intl.DisplayNames([ui.baseName], { type: "language", fallback: "none" });
  const collator = new Intl.Collator(ui.baseName);
  const choices = Object.entries(languageIndex.locales).map(([tag, count]) => {
    const label = tag === "en-001" && ui.language === "en"
      ? languageNames["en-001"]
      : labels.of(tag) ?? languageNames[tag as keyof typeof languageNames];
    // The count covers standard emoji. Subdivision names vary independently.
    const partial = count < languageIndex.locales.en * 0.95;
    const note = languageIndex.flagsOnly.includes(tag)
      ? strings?.flagsOnly ?? "flags only"
      : partial ? strings?.partial ?? "partial" : "";
    return new Option(note ? `${label} (${note})` : label, tag);
  });
  choices.sort((a, b) => collator.compare(a.text, b.text));
  for (const choice of choices) choice.text += ` ${localeFlag(choice.value)}`;
  select.append(...choices);
  const updateTitle = () => { select.title = select.selectedOptions[0]?.text ?? ""; };
  select.addEventListener("change", updateTitle);
}

/**
 * Load options from storage
 */
async function loadOptions(): Promise<TooltipOptions> {
  return new Promise((resolve) => {
    chrome.storage.sync.get(DEFAULT_OPTIONS, (result) => {
      resolve(result as TooltipOptions);
    });
  });
}

/**
 * Save options to storage
 */
async function saveOptions(options: TooltipOptions): Promise<void> {
  return new Promise((resolve) => {
    chrome.storage.sync.set(options, () => {
      resolve();
    });
  });
}

/**
 * Show a brief status message
 */
function showStatus(message: string): void {
  const statusEl = document.getElementById("status");
  if (statusEl) {
    statusEl.textContent = message;
    setTimeout(() => {
      statusEl.textContent = "";
    }, 1500);
  }
}

/**
 * Get current options from form
 */
function getFormOptions(): TooltipOptions {
  return {
    language: (document.getElementById("language") as HTMLSelectElement).value,
    enabled: (document.getElementById("enabled") as HTMLInputElement).checked,
    showEmoji: (document.getElementById("showEmoji") as HTMLInputElement)
      .checked,
    showName: (document.getElementById("showName") as HTMLInputElement).checked,
    showCodePoints: (
      document.getElementById("showCodePoints") as HTMLInputElement
    ).checked,
    showSkinTone: (document.getElementById("showSkinTone") as HTMLInputElement)
      .checked,
    showInEditableAreas: (
      document.getElementById("showInEditableAreas") as HTMLInputElement
    ).checked,
  };
}

/**
 * Set form values from options
 */
function setFormOptions(options: TooltipOptions): void {
  const select = document.getElementById("language") as HTMLSelectElement;
  select.value = options.language;
  select.title = select.selectedOptions[0]?.text ?? "";
  (document.getElementById("enabled") as HTMLInputElement).checked =
    options.enabled;
  (document.getElementById("showEmoji") as HTMLInputElement).checked =
    options.showEmoji;
  (document.getElementById("showName") as HTMLInputElement).checked =
    options.showName;
  (document.getElementById("showCodePoints") as HTMLInputElement).checked =
    options.showCodePoints;
  (document.getElementById("showSkinTone") as HTMLInputElement).checked =
    options.showSkinTone;
  (document.getElementById("showInEditableAreas") as HTMLInputElement).checked =
    options.showInEditableAreas;
}

/**
 * Update UI to reflect enabled/disabled state
 */
function updateEnabledState(enabled: boolean): void {
  const container = document.querySelector(".container");
  if (container) {
    container.classList.toggle("disabled", !enabled);
  }
}

function setDuplicateInstallBannerVisible(visible: boolean): void {
  document
    .getElementById("duplicateInstallBanner")
    ?.classList.toggle("is-hidden", !visible);
}

function refreshDuplicateInstallStatus(): void {
  try {
    chrome.runtime.sendMessage(
      { type: DUPLICATE_STATUS_REQUEST_MESSAGE },
      (response?: DuplicateStatusResponse) => {
        try {
          if (chrome.runtime.lastError) return;
        } catch {
          return;
        }

        setDuplicateInstallBannerVisible(
          response?.ok === true &&
            response.data?.duplicateDetected === true
        );
      }
    );
  } catch {
    setDuplicateInstallBannerVisible(false);
  }
}

function listenForDuplicateInstallStatus(): void {
  try {
    chrome.runtime.onMessage.addListener((message: RuntimeMessage) => {
      if (message.type === DUPLICATE_STATUS_CHANGED_MESSAGE) {
        refreshDuplicateInstallStatus();
      }
    });
  } catch {
    // The popup is short-lived; missing status updates are non-critical.
  }
}

function updateDevBadge(): void {
  document.getElementById("devBadge")?.classList.toggle("is-hidden", !__DEV__);
}

/**
 * Handle option change
 */
async function handleOptionChange(): Promise<void> {
  const options = getFormOptions();

  // Ensure at least name is shown if nothing useful selected
  if (!options.showEmoji && !options.showName && !options.showCodePoints && !options.showSkinTone) {
    options.showName = true;
    setFormOptions(options);
  }

  updatePreview(options);
  await saveOptions(options);
  showStatus(strings?.saved ?? "Saved");
}

/**
 * Handle enabled toggle change
 */
async function handleEnabledChange(): Promise<void> {
  const options = getFormOptions();
  updateEnabledState(options.enabled);
  await saveOptions(options);
  showStatus(options.enabled ? (strings?.enabled ?? "Enabled") : (strings?.disabled ?? "Disabled"));
}

/**
 * Initialize popup
 */
async function init(): Promise<void> {
  if (process.env.NODE_ENV === "development") {
    console.log("Emoji Revealer: Initializing popup (dev mode)");
  }

  updateDevBadge();

  localizePopup();
  populateLanguages();

  // Load saved options
  const options = await loadOptions();
  setFormOptions(options);
  updatePreview(options);
  updateEnabledState(options.enabled);
  refreshDuplicateInstallStatus();
  listenForDuplicateInstallStatus();

  // Load emoji version info
  try {
    const res = await fetch(chrome.runtime.getURL("emoji-data.json"));
    const data = await res.json();
    const versionEl = document.getElementById("version");
    if (versionEl && data.version) {
      const count = data.count;
      versionEl.textContent = `Emoji ${data.version} · ${count.toLocaleString()}${strings ? "" : " emojis"}`;
    }
  } catch { /* non-critical */ }

  // Add event listeners
  document.getElementById("language")?.addEventListener("change", handleOptionChange);
  document
    .getElementById("enabled")
    ?.addEventListener("change", handleEnabledChange);
  document
    .getElementById("showEmoji")
    ?.addEventListener("change", handleOptionChange);
  document
    .getElementById("showName")
    ?.addEventListener("change", handleOptionChange);
  document
    .getElementById("showCodePoints")
    ?.addEventListener("change", handleOptionChange);
  document
    .getElementById("showSkinTone")
    ?.addEventListener("change", handleOptionChange);
  document
    .getElementById("showInEditableAreas")
    ?.addEventListener("change", handleOptionChange);
}

document.addEventListener("DOMContentLoaded", init);

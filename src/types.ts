export type Mode = 'raw' | 'smart' | 'command';
export type Activation = 'hold' | 'toggle';
export type Model = 'whisper-1' | 'gpt-transcribe';
export type Phase = 'idle' | 'recording' | 'transcribing' | 'rewriting' | 'ready' | 'error';
export type PermissionKind = 'microphone' | 'accessibility';
export type Locale = 'en' | 'zh-TW';
export type HudPosition = 'top_left' | 'top_right' | 'bottom_left' | 'bottom_right' | 'bottom_center';
export const hudPositions: HudPosition[] = ['top_left', 'top_right', 'bottom_left', 'bottom_right', 'bottom_center'];
export type Language = 'system' | Locale;

export interface ShortcutCaptureEvent {
  phase: 'listening' | 'candidate' | 'cancelled' | 'error';
  shortcut: string;
  message: string;
}

export interface Settings {
  language: Language;
  mode: Mode;
  shortcut: string;
  activation: Activation;
  microphone: string;
  model: Model;
  dictionary: string[];
  history_enabled: boolean;
  autostart: boolean;
  mute_while_recording: boolean;
  hud_position: HudPosition;
}

export interface Status {
  phase: Phase;
  message: string;
  text: string;
  app: string;
  can_retry: boolean;
  seconds: number;
}

export interface Permissions {
  microphone: 0 | 1 | 2 | 3;
  accessibility: boolean;
}

export interface HistoryEntry {
  id: number;
  text: string;
  mode: string;
  app: string;
  seconds: number;
}

export interface Usage {
  requests: number;
  seconds: number;
  characters: number;
}

export interface Snapshot {
  locale: Locale;
  settings: Settings;
  status: Status;
  has_key: boolean;
  permissions: Permissions;
  history: HistoryEntry[];
  usage: Usage;
}

export const modes: readonly Mode[] = ['raw', 'smart', 'command'];

export function formatDuration(seconds: number, locale: Locale): string {
  const elapsed = Math.max(0, Math.floor(seconds));
  const minutes = Math.floor(elapsed / 60);
  const remainder = elapsed % 60;
  const secondsText = new Intl.NumberFormat(locale, { style: 'unit', unit: 'second', unitDisplay: 'short' }).format(remainder);
  if (!minutes) return secondsText;
  const minutesText = new Intl.NumberFormat(locale, { style: 'unit', unit: 'minute', unitDisplay: 'short' }).format(minutes);
  return `${minutesText} ${secondsText}`;
}

export function shortcutLabels(shortcut: string, locale: Locale): string[] {
  const labels: Record<string, string> = {
    alt: '⌥ Option',
    opt: '⌥ Option',
    option: '⌥ Option',
    command: '⌘ Command',
    cmd: '⌘ Command',
    meta: '⌘ Command',
    super: '⌘ Command',
    control: '⌃ Control',
    ctrl: '⌃ Control',
    shift: '⇧ Shift',
    space: locale === 'zh-TW' ? '空白鍵' : 'Space',
  };
  return shortcut.split('+').map((key) => labels[key.trim().toLowerCase()] ?? shortcutSymbols(key));
}

export function shortcutSymbols(shortcut: string): string {
  const symbols: Record<string, string> = {
    alt: '⌥', opt: '⌥', option: '⌥',
    command: '⌘', cmd: '⌘', meta: '⌘', super: '⌘',
    control: '⌃', ctrl: '⌃', shift: '⇧',
    space: 'Space', enter: '↩', tab: '⇥', backspace: '⌫', delete: '⌦',
    arrowleft: '←', arrowright: '→', arrowup: '↑', arrowdown: '↓',
    pageup: '⇞', pagedown: '⇟', home: '↖', end: '↘',
    equal: '=', minus: '−', bracketleft: '[', bracketright: ']', quote: "'",
    semicolon: ';', backslash: '\\', comma: ',', slash: '/', period: '.', backquote: '`',
    numpadadd: 'Num +', numpadsubtract: 'Num −', numpadmultiply: 'Num ×', numpaddivide: 'Num ÷',
    numpaddecimal: 'Num .', numpadequal: 'Num =', numpadenter: 'Num ↩',
  };
  return shortcut.split('+').map((key) => {
    const token = key.trim();
    return symbols[token.toLowerCase()] ?? token.replace(/^(?:Key([A-Z])|Digit([0-9]))$/i, '$1$2').replace(/^Numpad([0-9])$/i, 'Num $1');
  }).join('');
}

import { colorScheme, createMotion, effect, Image, reduceMotion, type ViewStyle } from 'nsh';
import { display } from './model';
import area from '../assets/symbols/area.png';
import quick from '../assets/symbols/quick.png';
import preset from '../assets/symbols/preset.png';
import last from '../assets/symbols/last.png';
import under from '../assets/symbols/under.png';
import delay from '../assets/symbols/delay.png';
import shell from '../assets/symbols/shell.png';
import paste from '../assets/symbols/paste.png';
import library from '../assets/symbols/library.png';
import hide from '../assets/symbols/hide.png';
import record from '../assets/symbols/record.png';
import pause from '../assets/symbols/pause.png';
import ink from '../assets/symbols/ink.png';
import audio from '../assets/symbols/audio.png';
import ocr from '../assets/symbols/ocr.png';
import translate from '../assets/symbols/translate.png';
import history from '../assets/symbols/history.png';
import run from '../assets/symbols/run.png';
import more from '../assets/symbols/more.png';
import next from '../assets/symbols/next.png';
import check from '../assets/symbols/check.png';
import stop from '../assets/symbols/stop.png';
import shield from '../assets/symbols/shield.png';
import folder from '../assets/symbols/folder.png';

import gear from '../assets/symbols/gear.png';
import learn from '../assets/symbols/learn.png';
import picker from '../assets/symbols/picker.png';
import movie from '../assets/symbols/movie.png';
import sidebar from '../assets/symbols/sidebar.png';
import search from '../assets/symbols/search.png';
import clear from '../assets/symbols/clear.png';
import handle from '../assets/symbols/handle.png';
import quit from '../assets/symbols/quit.png';
import up from '../assets/symbols/up.png';
import down from '../assets/symbols/down.png';
import command from '../assets/symbols/command.png';
import arrange from '../assets/symbols/arrange.png';

const symbols: Record<string, typeof area> = {
  area,
  quick,
  preset,
  last,
  under,
  delay,
  shell,
  paste,
  library,
  hide,
  record,
  pause,
  ink,
  audio,
  ocr,
  translate,
  history,
  run,
  more,
  next,
  check,
  stop,
  shield,
  folder,
  gear,
  learn,
  picker,
  movie,
  sidebar,
  search,
  clear,
  handle,
  quit,
  up,
  down,
  command,
  arrange,
  color: picker,
  edit: ink,
  example: ink,
};
export function Glyph(p: { name: string; size?: number; color?: string }) {
  return (
    <Image
      src={symbols[p.name]}
      style={{ width: p.size ?? 16, height: p.size ?? 16, tintColor: p.color || c().muted }}
    />
  );
}

const palettes = {
  light: {
    bg: '#f5f6f8',
    group: '#ffffff',
    groupEdge: '#101e3a08',
    separator: '#1e29400e',
    line: '#1e29401c',
    edge: '#101e3a12',
    text: '#191b20',
    muted: '#58616f',
    control: '#ffffff',
    field: '#eef0f4',
    blue: '#005fc7',
    accent: '#0666d5',
    hover: '#1e385011',
    pressed: '#1c385025',
    selected: '#006bdf1d',
    side: '#ebecef',
    navIcon: '#007aff',
    navGroup: '#727378',
    navSelection: '#00000018',
    sideTint: '#f6f7fa5c',
    off: '#818792',
    key: '#fafbfd',
    hint: '#eef5ff',
    danger: '#bd261e',
    shadow: '0 1px 3px #12233a12, 0 0.5px 1px #00152e12',
  },
  dark: {
    bg: '#1c1d20',
    group: '#292b2e',
    groupEdge: '#e6edff06',
    separator: '#e1eaff0e',
    line: '#e1eaff20',
    edge: '#e6edff0f',
    text: '#f5f6f9',
    muted: '#b4bbc6',
    control: '#46484e',
    field: '#202124',
    blue: '#78bdff',
    accent: '#0768d9',
    hover: '#eaf4ff13',
    pressed: '#e5efff27',
    selected: '#549fff38',
    side: '#25262b',
    navIcon: '#009aff',
    navGroup: '#929299',
    navSelection: '#ffffff24',
    sideTint: '#2223297a',
    off: '#777b85',
    key: '#383a3f',
    hint: '#253c5c',
    danger: '#ff837b',
    shadow: '0 1px 3px #0000003a, 0 0.5px 1px #00000025',
  },
};
export function c() {
  const base = palettes[colorScheme()];
  if (!display().contrast) return base;
  const strong = colorScheme() === 'dark' ? '#b5bac2' : '#646972';
  return {
    ...base,
    muted: base.text,
    navGroup: base.text,
    navIcon: base.blue,
    groupEdge: strong,
    separator: strong,
    line: strong,
    edge: strong,
    off: colorScheme() === 'dark' ? '#80838b' : strong,
    shadow: 'none',
  };
}
export const solid = () => display().solid || display().contrast;
export const still = () => reduceMotion() || display().still;
export const focus = () => ({ borderColor: c().blue, boxShadow: `0 0 0 2px ${c().blue}` });
export const pressed = () => ({ opacity: 0.76, transform: still() ? 'none' : 'scale(0.97)' });
// Only the navigation layer and floating actions receive glass. Content stays on opaque surfaces.
export function material(role: 'segments' | 'action' | 'notice'): ViewStyle {
  const theme = c();
  const action = role === 'action';
  const fallback = action ? theme.accent : role === 'segments' ? theme.field : theme.group;
  if (solid()) {
    return { backgroundColor: fallback, borderWidth: 1, borderColor: theme.line, glassEffect: 'none' };
  }
  const modern = display().glass;
  return {
    backgroundColor: modern ? 'transparent' : action ? theme.accent : fallback + 'cf',
    backdropFilter: 'blur(26px)',
    glassEffect: !modern ? 'none' : action && !still() ? 'regular interactive' : 'regular',
    glassTintColor: modern && action ? theme.accent : undefined,
    borderColor: modern ? 'transparent' : theme.edge,
    borderWidth: 1,
    boxShadow: modern ? 'none' : theme.shadow,
  };
}
// ω = 2π / 0.314 s, ζ = 1. NSH retains the presentation value and velocity on retarget.
export function followX(target: () => number) {
  const motion = createMotion({ initial: { translateX: target() } });
  let previous = target();
  effect(() => {
    const next = target();
    if (still()) {
      motion.stop();
      motion.translateX.set(next);
    } else if (previous !== next) {
      void motion.play({
        keyframes: { translateX: [previous, next] },
        spring: { mass: 1, stiffness: 400, damping: 40 },
      });
    }
    previous = next;
  });
  return motion.transform;
}

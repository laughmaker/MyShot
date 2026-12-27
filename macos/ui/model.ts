import { signal, Storage } from 'nsh';
import { Application, GlobalShortcut, isAvailable, Menu, type MenuItem, Tray, Window } from 'nsh/desktop';
import process, { type ChildProcess } from 'process';
import tray from '../assets/tray.svg';

export const actions = [
  ['area', '选择区域截图', 'a', 'viewfinder'],
  ['quick', '快速截图', 'q', 'bolt'],
  ['preset', '预设区域尺寸截图', 'g', 'rectangle.dashed'],
  ['last', '截图上次区域', 'x', 'arrow.counterclockwise'],
  ['under', '截图光标下的窗口', 'z', 'macwindow'],
  ['delay', '延时全屏截图', 'd', 'timer'],
  ['shell', '带壳截图', 'r', 'laptopcomputer'],
  ['paste', '从剪贴板贴图', 's', 'pin'],
  ['library', '打开贴图库', 'f', 'square.grid.2x2'],
  ['hide', '隐藏/显示全部贴图', 'h', 'eye.slash'],
  ['record', '开始 / 停止录屏', 'w', 'record.circle'],
  ['pause', '暂停 / 继续录屏', 'p', 'pause.circle'],
  ['ink', '开始 / 停止标注', 'b', 'pencil.tip'],
  ['audio', '打开录音窗口 / 停止录音', 'e', 'waveform'],
  ['ocr', 'OCR 文字识别', 'o', 'text.viewfinder'],
  ['translate', '截图翻译', 't', 'translate'],
] as const;
export const annotation = [
  '矩形',
  '椭圆',
  '直线',
  '箭头',
  '画笔',
  '马赛克',
  '文字',
  '步骤标注',
  '高亮',
  '测量',
  '放大镜',
  '贴图',
  'OCR',
  '长截图',
  '横向长截图',
  '标注编辑器',
  '录制 GIF',
  '水印',
  '抠图',
  '内容擦除',
  '原位翻译',
  '清空',
  '去水印',
];
export const shortcuts = '1234567890ftoshegwkxlqr';
export const toolNames = [...annotation, '撤销', '重做', '另存为', '取消', '保存', '复制', '更新贴图'];
export const fixedKeys = ['⌘Z', '⇧⌘Z', '⌘S', 'Esc', '空格', '↩', '↩'];
export const defaultOrder = [
  0,
  1,
  2,
  3,
  4,
  5,
  6,
  7,
  8,
  9,
  11,
  23,
  24,
  12,
  26,
  13,
  14,
  16,
  17,
  18,
  19,
  20,
  22,
  15,
  10,
  21,
  25,
  27,
  28,
  29,
];
export function toolOrder() {
  const order = String(get('toolOrder') || '').split(',').filter(Boolean).map(Number);
  return [...new Set([...order, ...defaultOrder].filter((i) => defaultOrder.includes(i)))];
}
export function moveTool(id: number, to: number) {
  const order = toolOrder();
  const i = order.indexOf(id);
  if (i < 0 || to === i || to < 0 || to >= order.length) return;
  order.splice(i, 1);
  order.splice(to, 0, id);
  set('toolOrder', order.join(','));
}
export function resetList(prefix: string) {
  apply(Object.fromEntries(Object.entries(defaults).filter(([k]) => k.startsWith(prefix))));
}

export type Value = string | boolean | number;
export type Options = Record<string, Value>;
export const defaults: Options = {
  cross: true,
  sound: true,
  cursor: false,
  rightExit: true,
  doubleCopy: true,
  doubleAction: '复制到剪贴板',
  tips: true,
  delay: 3,
  width: 400,
  height: 300,
  format: 'PNG',
  saveDir: '',
  videoDir: '',
  audioDir: '',
  saveCopy: false,
  copySave: false,
  scale: '高清',
  copyScale: '高清',
  doubleOption: true,
  rounded: true,
  radius: 18,
  shadow: true,
  shadowSize: 18,
  shadowColor: '黑色',
  shell: 'MacBook Pro 14″ · 深空黑',
  hash: true,
  profile: 'sRGB',
  customColor: '[NSColor colorWithRed:_R/255.0 green:_G/255.0 blue:_B/255.0 alpha:1.0];',
  pinRadius: 8,
  pinRounded: true,
  pinOpacity: 100,
  pinButtons: true,
  pinDouble: true,
  pinAll: true,
  pinCount: 10,
  pinUpdate: true,
  ocrCopy: false,
  ocrDirect: false,
  joinLines: false,
  qr: true,
  continuous: false,
  language: '自动',
  recognizer: 'Apple Vision',
  smartJoin: false,
  sourceLanguage: '自动',
  translateAction: '仅显示',
  target: '自动',
  translationJoin: true,
  fixedOCR: false,
  translation: 'Apple 翻译',
  history: false,
  historyDays: 7,
  historyMB: 1024,
  historyFormat: 'PNG',
  fps: 30,
  quality: '高清',
  recordDelay: 3,
  systemAudio: false,
  mic: false,
  recordCursor: true,
  clicks: true,
  clickSize: 50,
  clickColor: '强调色',
  clickStyle: '圆环',
  clickAnimate: true,
  modifiers: false,
  camera: false,
  gifFPS: 10,
  gifScale: 100,
  gifDelay: 3,
  gifCursor: true,
  gifClicks: true,
  cameraMirror: true,
  cameraShape: '圆角矩形',
  cameraSize: '中',
  maxTime: 0,
  afterRecord: '无额外操作',
  afterAudio: '无额外操作',
  audioFormat: 'M4A',
  audioMono: false,
  audioVolume: 100,
  audioSystem: false,
  audioMic: true,
  inkColor: '#ff3b30',
  thickness: 3,
  showTooltip: true,
  showTray: true,
  showDock: true,
  keys: true,
  remember: false,
  lineSnap: false,
  expandedTools: false,
  toolOrder: defaultOrder.join(','),
  tipDelay: 0.5,
  boxRound: false,
  boxFill: false,
  ovalFill: false,
  arrowMode: '渐宽箭头',
  penMode: '纯色',
  mosaicMode: '马赛克',
  noteFont: '',
  textFont: '',
  textMode: '无',
  stepMode: '水滴形',
  measureMode: '原图像素',
  maskOpacity: 45,
  highlightMode: '矩形',
  openInEditor: false,
  askSave: false,
  askVideo: false,
  askAudio: false,
  copyContent: '仅图像',
  doubleModifier: 'Option',
  opener: '',
  pinCapture: '无额外操作',
  modifierPosition: '左下角',
  modifierSize: 60,
  modifierDelay: 1,
  modifierTheme: '自动',

  action: '保存至剪贴板',
  quickAction: '保存至剪贴板',
  shellDelay: 0,
};
for (const [id, , key] of actions) defaults['key_' + id] = 'ctrl+' + key;
for (const i of defaultOrder) defaults['visible_' + i] = true;
annotation.forEach((_, i) => {
  defaults['tool_' + i] = shortcuts[i];
});
export const settings = signal<Options>({ ...defaults });
export const get = (k: string) => settings()[k];
export const enabled = (k: string) => get(k) === true;
export const page = signal('截图');
export const sidebarVisible = signal(true);
export function toggleSidebar() {
  sidebarVisible.set(!sidebarVisible());
  refreshMenu();
}
export const subpage = signal('偏好设置');
export const status = signal('');
export const permissions = signal<Record<string, boolean>>({});
export const display = signal({ solid: false, contrast: false, glass: true, still: false });
export const activeKeys = signal<Record<string, string>>({});
export const recording = signal('');
export const ready = signal(false);
export const historyUsage = signal('');
export const login = signal(false);
let worker: ChildProcess | undefined;
let noteTimer: ReturnType<typeof setTimeout> | undefined;
let generation = 0;
let closing = false;
let started = false;
export function note(s: string) {
  status.set(s);
  if (noteTimer) clearTimeout(noteTimer);
  noteTimer = setTimeout(() => status.set(''), 5200);
}
export function showSettings(tab?: string) {
  if (tab) page.set(tab);
  const win = Window.get('main');
  win?.show();
  win?.focus();
}
function receive(line: string) {
  let data: {
    event: string;
    value: string;
    flags?: Record<string, boolean>;
    display?: ReturnType<typeof display>;
  };
  try {
    data = JSON.parse(line);
  } catch {
    return;
  }
  if (data.display) display.set(data.display);
  if (data.event === 'hello') {
    ready.set(true);
    permissions.set(data.flags || {});
  }
  if (data.event === 'permissions') permissions.set(data.flags || {});
  if (data.event === 'message') note(data.value);
  if (data.event === 'historyUsage') historyUsage.set(data.value);
  if (data.event === 'historyDisabled') set('history', false);
  if (data.event === 'device') set('shell', data.value);
  if (data.event === 'opener') set('opener', data.value);
  if (data.event === 'noteFont' || data.event === 'textFont') set(data.event, data.value);
  if (data.event === 'settings') showSettings(data.value);
  if (data.event === 'quit') run('quit');
  if (data.event === 'reset') {
    apply({ ...defaults });
    showSettings('通用');
    note('已恢复设置和快捷键');
  }
  if (data.event === 'recording') {
    recording.set(data.value);
    refreshMenu();
  }
  if (data.event === 'finished' && closing) {
    Application.quit();
  }
}
function send(cmd: string, path = '') {
  if (!isAvailable) return;
  try {
    if (!worker) {
      const child = process.spawn('asset:/worker/ShotEngine', [], { stdin: 'pipe', lines: true });
      worker = child;
      child.on('stdout', receive).on('stderr', (line) => console.warn(line.slice(0, 220))).on(
        'exit',
        (result) => {
          if (worker !== child) return;
          ready.set(false);
          worker = undefined;
          if (closing) {
            Application.quit();
          } else {
            recording.set('');
            refreshMenu();
            note(`原生模块已停止，请重试（${result.code ?? result.signal}）`);
            showSettings();
          }
        },
      );
    }
    worker.write(JSON.stringify({ cmd, path, options: settings() }) + '\n');
  } catch (e) {
    worker = undefined;
    if (String(e).includes('in development')) {
      if (cmd !== 'config') note('请在打包后的应用中使用截图和录制。');
    } else {
      note('原生模块启动失败，请重新打开应用。');
      console.error(String(e));
    }
    showSettings();
  }
}
export function run(cmd: string, path = '') {
  if (!isAvailable) {
    note('请在 macOS 应用中使用');
    return;
  }
  if (cmd === 'settings') {
    showSettings();
    return;
  }
  if (cmd === 'quit') {
    if (recording()) {
      closing = true;
      send('finish');
    } else Application.quit();
    return;
  }
  // Capture the desktop as the user left it. Only explicit window commands change visibility.
  send(cmd, path);
}
export function labelKey(key: string) {
  return key.toLowerCase().replace('ctrl+', '⌃').replace('alt+', '⌥').replace('shift+', '⇧').replace(
    'cmd+',
    '⌘',
  ).toUpperCase();
}
export function apply(changes: Options) {
  settings.set({ ...settings(), ...changes });
  Storage.setItem('preferences-v1', JSON.stringify(settings())).catch(() => note('设置未能写入本机'));
  if (!isAvailable || !started) return;
  if (Object.keys(changes).some((k) => k.startsWith('key_') || k === 'keys')) void registerKeys();
  if ('showTray' in changes || 'showDock' in changes) refreshMenu();
  if (ready() || 'showDock' in changes) send('config');
}
export function set(k: string, v: Value) {
  apply({ [k]: v });
}
export function changeLogin() {
  if (!isAvailable) return;
  Application.setLaunchAtLogin(!login()).then(() => Application.launchAtLogin()).then((v) => login.set(v))
    .catch(() => note('无法更改登录项。请将应用放入「应用程序」后重试。'));
}
async function registerKeys() {
  const epoch = ++generation;
  GlobalShortcut.unregisterAll();
  const registered: Record<string, string> = {};
  if (enabled('keys')) {
    const requests = actions.map(async ([id]) => {
      const shortcut = String(get('key_' + id));
      if (!shortcut) return;
      let key = shortcut, ok = false;
      try {
        ok = await GlobalShortcut.register(key, () => run(id));
        if (!ok && generation === epoch && /^(alt|ctrl)\+[a-z]$/.test(key)) {
          key = 'ctrl+alt+' + key.slice(-1);
          if (!actions.some(([other]) => get('key_' + other) === key)) {
            ok = await GlobalShortcut.register(key, () => run(id));
          }
        }
      } catch {
        ok = false;
      }
      registered[id] = ok ? key : '';
    });
    await Promise.all(requests);
  }
  if (epoch === generation) {
    activeKeys.set(registered);
    refreshMenu();
  }
}
export function unavailable(cmd: string) {
  const phase = recording();
  if (cmd === 'pause') return !phase || phase === 'preparing' || phase === 'finishing';
  if (cmd === 'record' || cmd === 'audio') return phase === 'finishing';
  return cmd === 'gif' && !!phase;
}
function refreshMenu() {
  if (!isAvailable) return;
  const item = (index: number): MenuItem => {
    const [id, name, , symbol] = actions[index];
    const label = id === 'record' && recording()
      ? recording() === 'finishing' ? '正在导出…' : '停止录制'
      : id === 'pause' && recording() === 'paused'
      ? '继续录制'
      : name;
    return {
      label,
      symbol,
      shortcut: activeKeys()[id] || undefined,
      onSelect: () => run(id),
      disabled: unavailable(id),
    };
  };
  const entry = (label: string, symbol: string, cmd: string): MenuItem => ({
    label,
    symbol,
    onSelect: () => run(cmd),
  });
  const sep: MenuItem = { type: 'separator' };
  const list: MenuItem[] = [
    item(0),
    item(1),
    item(4),
    entry('全屏截图', 'display', 'full'),
    { label: '更多截图方式', symbol: 'rectangle.dashed', submenu: [item(2), item(3), item(5), item(6)] },
    entry('标注图片…', 'pencil.tip', 'edit'),
    sep,
    item(7),
    item(8),
    item(9),
    entry('截图历史…', 'clock.arrow.circlepath', 'history'),
    sep,
    item(10),
    item(11),
    item(12),
    { ...entry('录制 GIF', 'film', 'gif'), disabled: unavailable('gif') },
    item(13),
    sep,
    item(14),
    item(15),
    entry('取色', 'eyedropper', 'color'),
    sep,

    { label: '偏好设置…', symbol: 'gearshape', shortcut: 'cmd+,', onSelect: () => showSettings() },
    { label: '退出 MyShot', shortcut: 'cmd+q', onSelect: () => run('quit') },
  ];
  const settingsItem: MenuItem = {
    label: '设置…',
    symbol: 'gearshape',
    shortcut: 'cmd+,',
    onSelect: () => showSettings(),
  };
  const quit: MenuItem = { label: '退出 MyShot', shortcut: 'cmd+q', onSelect: () => run('quit') };
  const editFile: MenuItem = { ...entry('打开图片并标注…', 'pencil.tip', 'edit'), shortcut: 'cmd+o' };
  const menu: MenuItem[] = [
    {
      label: 'MyShot',
      submenu: [
        { role: 'about', label: '关于 MyShot' },
        sep,
        settingsItem,
        sep,
        { role: 'hide', label: '隐藏 MyShot' },
        { role: 'hideOthers', label: '隐藏其他应用' },
        { role: 'showAll', label: '全部显示' },
        sep,
        quit,
      ],
    },
    {
      label: '文件',
      submenu: [
        editFile,
        { ...entry('打开项目…', 'doc', 'project'), shortcut: 'cmd+shift+o' },
        entry('截图历史…', 'clock.arrow.circlepath', 'history'),
        item(8),
        sep,
        { role: 'close', label: '关闭窗口', shortcut: 'cmd+w' },
      ],
    },
    {
      label: '编辑',
      submenu: [
        { role: 'undo', label: '撤销' },
        { role: 'redo', label: '重做' },
        sep,
        { role: 'cut', label: '剪切' },
        { role: 'copy', label: '拷贝' },
        { role: 'paste', label: '粘贴' },
        { role: 'selectAll', label: '全选' },
      ],
    },
    {
      label: '截图',
      submenu: [
        item(0),
        item(1),
        item(2),
        item(3),
        item(4),
        item(5),
        item(6),
        entry('全屏截图', 'display', 'full'),
        sep,
        item(7),
        item(9),
        item(14),
        item(15),
        entry('取色', 'eyedropper', 'color'),
      ],
    },
    {
      label: '录制',
      submenu: [
        item(10),
        item(11),
        item(12),
        { ...entry('录制 GIF', 'film', 'gif'), disabled: unavailable('gif') },
        sep,
        item(13),
        entry('打开录制恢复文件夹', 'folder', 'drafts'),
      ],
    },
    {
      label: '显示',
      submenu: [
        {
          label: sidebarVisible() ? '隐藏侧边栏' : '显示侧边栏',
          symbol: 'sidebar.left',
          shortcut: 'ctrl+cmd+s',
          onSelect: toggleSidebar,
        },
        sep,
        {
          label: '在 Dock 中显示图标',
          checked: enabled('showDock'),
          onSelect: () => set('showDock', !enabled('showDock')),
        },
        {
          label: '显示菜单栏图标',
          checked: enabled('showTray'),
          onSelect: () => set('showTray', !enabled('showTray')),
        },
        sep,
        { role: 'toggleFullScreen', label: '切换全屏幕' },
      ],
    },
    {
      label: '窗口',
      submenu: [{ role: 'minimize', label: '最小化' }, { role: 'zoom', label: '缩放' }, sep, {
        label: 'MyShot 设置',
        onSelect: () => showSettings(),
      }],
    },
    {
      label: '帮助',
      submenu: [
        { label: '使用教程', onSelect: () => showSettings('学习') },
        entry('试用标注', 'pencil.tip', 'example'),
        { label: '检查权限…', onSelect: () => showSettings('通用') },
      ],
    },
  ];
  Menu.setApplicationMenu(menu);
  Menu.setDockMenu([item(0), editFile, item(10), sep, settingsItem]);
  if (!enabled('showTray') && !recording()) {
    Tray.set(null);
    return;
  }
  Tray.set({
    icon: tray,
    tooltip: 'MyShot',
    title: recording() ? [{ text: recording() === 'paused' ? 'Ⅱ' : '●', color: '#ff453a' }] : [],
    menu: list,
  });
}
export function start() {
  if (!isAvailable || started) return;
  started = true;
  Application.setQuitMode('explicit');
  refreshMenu();
  Application.on('reopen', () => showSettings());
  let loaded = false;
  const pending: string[] = [];
  Application.on('openFiles', ({ paths }) => {
    for (const p of paths) {
      if (/\.(png|jpe?g|tiff?|heic|webp|myshot|ishotnsh)$/i.test(p)) {
        if (loaded) run('file', p);
        else pending.push(p);
      }
    }
  });
  Application.on('quit', () => {
    closing = true;
    worker?.end();
  });
  Application.on('quitRequest', () => run('quit'));
  Application.setQuitRequestOptions({ system: true });
  Application.launchAtLogin().then((v) => login.set(v)).catch(() => {});
  Storage.getItem('preferences-v1').then((s) => {
    if (s) {
      const stored = JSON.parse(s);
      settings.set({
        ...defaults,
        ...stored,
        copyScale: stored.copyScale ?? stored.scale ?? defaults.copyScale,
      });
    }
  }).catch(() => note('已使用默认设置')).finally(() => {
    refreshMenu();
    void registerKeys();
    send('config');
    loaded = true;
    for (const p of pending) run('file', p);
  });
}

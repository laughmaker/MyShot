import { colorScheme, Image, mount, signal, Storage, Text, View } from 'nsh';
import { Application, GlobalShortcut, isAvailable, Window } from 'nsh/desktop';
import process, { type ChildProcess } from 'process';
import icon from './AppIcon.png';

const modes = ['区域截图', '全屏截图', '滚动长截图', '打开图片', '粘贴图片', '录制 GIF'] as const;
const actions = ['area', 'full', 'scroll', 'file', 'paste', 'gif'];
const hints = ['拖动框选，松开后标注', '在编辑器中打开整张截图', '选择区域，逐段向下拼接', '标注本地图片', '编辑剪贴板里的图片', '框选后录制短动画'];
const delay = signal(0), hide = signal(false), status = signal('回车复制，Ctrl + S 保存，Esc 取消。');
const busy = signal(false), hotkey = signal(false);
const key = 'ctrl+shift+a';
let child: ChildProcess | undefined;
let started = false;
const theme = () => colorScheme() === 'dark'
  ? { bg: '#191c22', fg: '#f5f7fa', muted: '#b2bccd', card: '#272c34', edge: '#424957', active: '#214576', ink: '#b9dbff' }
  : { bg: '#f2f5f9', fg: '#172234', muted: '#536379', card: '#ffffff', edge: '#d8dfe9', active: '#e0edff', ink: '#0a54a9' };

function save() {
  void Storage.setItem('desktop', JSON.stringify({ delay: delay(), hide: hide(), key: hotkey() }))
    .catch(() => status.set('这次的设置无法保留到下一次启动。'));
}
async function shortcut(enable: boolean) {
  if (!isAvailable) return;
  if (!enable) GlobalShortcut.unregister(key);
  let ok = false;
  try { ok = enable && await GlobalShortcut.register(key, () => launch(0)); } catch { /* reported below */ }
  hotkey.set(ok);
  status.set(ok ? '在其他应用按 Ctrl + Shift + A 即可框选。' : enable ? '快捷键未获准或已被占用，请使用区域截图按钮。' : '全局快捷键已关闭。');
  save();
}
function launch(i: number) {
  if (!isAvailable || busy()) return;
  const win = Window.get('main');
  const concealed = hide() && i !== 3 && i !== 4;
  const end = (failed: boolean) => {
    busy.set(false);
    child = undefined;
    if (concealed) win?.show();
    status.set(failed ? '无法启动截图工具，请检查安装是否完整。' : '回车复制，Ctrl + S 保存，Esc 取消。');
  };
  busy.set(true);
  status.set('请在截图窗口中完成操作，按 Esc 返回。');
  try {
    if (concealed) win?.hide();
    const worker = process.platform === 'windows' ? 'asset:/worker/ShotEngine.exe' : 'asset:/worker/ShotEngine';
    child = process.spawn(worker, [actions[i], String(delay())]);
    child.on('exit', result => {
      if (result.code !== 0) console.warn('ShotEngine', result.errorCode ?? result.code ?? result.signal);
      end(result.code !== 0);
    });
  } catch (error) {
    console.warn('ShotEngine', (error as { code?: string }).code ?? 'launch error');
    end(true);
  }
}
function start() {
  if (started || !isAvailable) return;
  started = true;
  Application.setQuitMode('lastWindowClosed');
  Application.on('reopen', () => { const w = Window.get('main'); w?.show(); w?.restore(); w?.focus(); });
  Application.on('quit', () => GlobalShortcut.unregisterAll());
  void Storage.getItem('desktop').then(raw => {
    const settings = JSON.parse(raw || '{}');
    if ([0, 3, 5].includes(settings.delay)) delay.set(settings.delay);
    hide.set(settings.hide === true);
    if (settings.key === true) void shortcut(true);
  }).catch(() => status.set('已使用默认设置。'));
}
function Action(p: { index: number }) {
  const i = p.index, primary = i === 0;
  return (
    <View role='button' accessibilityLabel={modes[i]} accessibilityState={{ disabled: busy() }}
      onPress={() => launch(i)} focusable hoverStyle={{ opacity: 0.84 }} activeStyle={{ opacity: 0.68 }}
      focusStyle={{ borderColor: '#549aff', borderWidth: 2 }}
      style={{ flex: 1, paddingHorizontal: 17, justifyContent: 'center', height: 80, borderRadius: 14, gap: 6,
        backgroundColor: primary ? '#0965d6' : theme().card, borderColor: primary ? '#0965d6' : theme().edge,
        borderWidth: 1, opacity: busy() ? 0.6 : 1 }}>
      <Text style={{ color: primary ? '#ffffff' : theme().fg, fontWeight: 600, fontSize: 16 }}>{modes[i]}</Text>
      <Text style={{ color: primary ? '#eef5ff' : theme().muted, fontSize: 13 }}>{hints[i]}</Text>
    </View>
  );
}
function Choice(p: { title: string; selected: () => boolean; press: () => void }) {
  return <View role='button' focusable accessibilityLabel={p.title} onPress={p.press}
    accessibilityState={{ selected: p.selected() }} focusStyle={{ borderColor: '#459bff' }}
    hoverStyle={{ opacity: 0.8 }} activeStyle={{ opacity: 0.65 }}
    style={{ paddingVertical: 7, paddingHorizontal: 12, borderRadius: 9, borderWidth: 1,
      backgroundColor: p.selected() ? theme().active : theme().card, borderColor: p.selected() ? '#579cf5' : theme().edge }}>
    <Text style={{ fontSize: 13, fontWeight: 500, color: p.selected() ? theme().ink : theme().muted }}>{p.title}</Text>
  </View>;
}
function Panel() {
  return <View style={{ flex: 1, padding: 24, gap: 12, backgroundColor: theme().bg }}>
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10, marginBottom: 4 }}>
      <Image src={icon} style={{ width: 48, height: 48 }} />
      <Text style={{ fontSize: 25, fontWeight: 700, color: theme().fg }}>MyShot</Text>
      <View style={{ flex: 1 }} />
      <Text style={{ fontSize: 13, color: theme().muted }}>0.4.2</Text>
    </View>
    {[0, 2, 4].map(i => <View style={{ flexDirection: 'row', gap: 12 }}><Action index={i} /><Action index={i + 1} /></View>)}
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 6 }}>
      <Text style={{ color: theme().fg, fontSize: 14 }}>截图延时</Text>
      {[0, 3, 5].map(s => <Choice title={s ? `${s} 秒` : '立即'} selected={() => delay() === s} press={() => { delay.set(s); save(); }} />)}
      <View style={{ flex: 1 }} />
      <Choice title='截图时隐藏本窗口' selected={hide} press={() => { hide.set(!hide()); save(); }} />
    </View>
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
      <Choice title='Ctrl + Shift + A' selected={hotkey} press={() => void shortcut(!hotkey())} />
      <Text style={{ color: theme().muted, fontSize: 13 }}>{hotkey() ? '区域截图快捷键已开启' : '点击启用区域截图快捷键'}</Text>
    </View>
    <Text style={{ fontSize: 13, color: theme().muted }}>{status()}</Text>
  </View>;
}
function App() {
  start();
  if (!isAvailable) return <Panel />;
  return <Window id='main' title='MyShot' defaultSize={{ width: 602, height: 536 }} minSize={{ width: 562, height: 520 }}
    defaultPosition='center' resizable minimizable taskbar onClosePress={() => { if (!busy()) Application.quit(); else status.set('请先完成或取消当前截图。'); }} closeOnPress={false}>
    <Panel />
  </Window>;
}
mount(App);

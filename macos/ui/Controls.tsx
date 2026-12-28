import { effect, fontScale, type JSX, type KeyEvent, signal, Text, View, type ViewRef } from 'nsh';
import { Input, Tooltip } from 'nsh/base';
import { FileDialog, Menu } from 'nsh/desktop';
import {
  actions,
  activeKeys,
  annotation,
  apply,
  defaults,
  enabled,
  fixedKeys,
  get,
  labelKey,
  moveTool,
  note,
  run,
  set,
  shortcuts,
  toolNames,
  toolOrder,
  unavailable,
  type Value,
} from './model';

import { c, focus, followX, Glyph, material, pressed } from './Design';
type Contents = { children?: JSX.Element };
export function Label(p: Contents & { muted?: boolean; size?: number; strong?: boolean; blue?: boolean }) {
  return (
    <Text
      style={{
        fontSize: p.size || 13,
        color: p.blue ? c().blue : p.muted ? c().muted : c().text,
        fontWeight: p.strong ? 600 : 400,
        letterSpacing: (p.size || 13) >= 18 ? -0.4 : (p.size || 13) < 13 ? 0.16 : 0,
      }}
    >
      {p.children}
    </Text>
  );
}
export function Button(
  p: {
    title: string;
    press: () => void;
    primary?: boolean;
    small?: boolean;
    symbol?: string;
    destructive?: boolean;
    disabled?: boolean;
  },
) {
  return (
    <View
      role='button'
      accessibilityLabel={p.title}
      onPress={p.disabled ? undefined : p.press}
      accessibilityState={{ disabled: !!p.disabled }}
      focusable={!p.disabled}
      hitSlop={2}
      hoverStyle={{ opacity: p.disabled ? 1 : 0.9 }}
      activeStyle={p.primary ? { opacity: 0.84 } : pressed()}
      focusStyle={focus()}
      style={{
        minHeight: p.primary ? 34 : p.small ? 25 : 28,
        paddingVertical: p.primary ? 6 : 3,
        paddingHorizontal: p.primary ? 15 : p.small ? 11 : 13,
        justifyContent: 'center',
        alignItems: 'center',
        flexDirection: 'row',
        gap: 6,
        borderRadius: 20,
        flexShrink: 0,
        ...(p.disabled
          ? { backgroundColor: c().field, borderColor: c().edge, borderWidth: 0.7 }
          : p.primary
          ? material('action')
          : { backgroundColor: c().control, borderColor: c().edge, borderWidth: 0.7, boxShadow: c().shadow }),
      }}
    >
      {p.symbol && <Glyph name={p.symbol} size={15} color={p.primary ? '#ffffff' : c().blue} />}
      <Text
        style={{
          fontSize: p.small ? 12 : 13,
          fontWeight: p.primary ? 600 : 500,
          color: p.disabled ? c().muted : p.primary ? '#ffffff' : p.destructive ? c().danger : c().text,
        }}
      >
        {p.title}
      </Text>
    </View>
  );
}
export function Group(p: Contents & { name?: string; hint?: string }) {
  return (
    <View style={{ gap: 8, marginBottom: 22, flexShrink: 0 }}>
      {p.name && (
        <View style={{ paddingHorizontal: 4 }}>
          <Label size={13.5} strong>{p.name}</Label>
        </View>
      )}
      <View
        style={{
          backgroundColor: c().group,
          borderColor: c().groupEdge,
          borderWidth: 0.65,
          borderRadius: 16,
          borderCurve: 'continuous',
          paddingHorizontal: 16,
          paddingVertical: 2,
        }}
      >
        {p.children}
      </View>
      {p.hint && (
        <Text
          style={{
            fontSize: 12,
            lineHeight: Math.max(18, Math.ceil(17 * fontScale())),
            paddingHorizontal: 4,
            color: c().muted,
          }}
        >
          {p.hint}
        </Text>
      )}
    </View>
  );
}
export function Row(
  p: Contents & { label: string; hint?: string; last?: boolean; symbol?: string; dragId?: number },
) {
  return (
    <View
      style={{
        flexDirection: 'row',
        alignItems: 'center',
        gap: 10,
        minHeight: 43,
        paddingVertical: 7,
        borderBottomWidth: p.last ? 0 : 0.5,
        borderColor: c().separator,
      }}
    >
      {p.symbol && <Glyph name={p.symbol} size={17} />}
      <View dragValue={p.dragId} style={{ flex: 1, gap: 3 }}>
        <Label>{p.label}</Label>
        {p.hint && <Label size={12} muted>{p.hint}</Label>}
      </View>
      {p.children}
    </View>
  );
}
export function Toggle(p: { on: boolean; press: () => void; name: string }) {
  const thumb = followX(() => p.on ? 14 : 0);
  return (
    <View
      role='switch'
      accessibilityLabel={p.name}
      accessibilityState={{ checked: p.on }}
      onPress={p.press}
      focusable
      hitSlop={5}
      activeStyle={pressed()}
      focusStyle={focus()}
      style={{
        width: 36,
        height: 22,
        padding: 2,
        backgroundColor: p.on ? c().accent : c().off,
        borderRadius: 11,
        justifyContent: 'center',
      }}
    >
      <View
        style={{
          width: 18,
          height: 18,
          borderRadius: 9,
          backgroundColor: '#fff',
          boxShadow: '0 1px 3px #00000044',
          transform: thumb,
        }}
      />
    </View>
  );
}
export function Check(p: { id: string; label: string; hint?: string; last?: boolean }) {
  return (
    <Row label={p.label} hint={p.hint} last={p.last}>
      <Toggle name={p.label} on={enabled(p.id)} press={() => set(p.id, !enabled(p.id))} />
    </Row>
  );
}
export function Choice(p: { id: string; label: string; list: Value[]; unit?: string; last?: boolean }) {
  const show = () =>
    Menu.popup(
      p.list.map((v) => ({
        label: String(v) + (typeof v === 'number' ? p.unit || '' : ''),
        checked: get(p.id) === v,
        onSelect: () => set(p.id, v),
      })),
    );
  return (
    <Row label={p.label} last={p.last}>
      <View
        onPress={show}
        role='button'
        accessibilityLabel={p.label}
        accessibilityValue={{ text: String(get(p.id)) + (typeof get(p.id) === 'number' ? p.unit || '' : '') }}
        focusable
        focusStyle={focus()}
        hoverStyle={{ borderColor: c().muted }}
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          minHeight: 27,
          paddingVertical: 3,
          gap: 10,
          backgroundColor: c().control,
          borderRadius: 14,
          paddingLeft: 11,
          paddingRight: 10,
          borderWidth: 0.6,
          borderColor: c().line,
          boxShadow: c().shadow,
        }}
        activeStyle={pressed()}
      >
        <Label>{String(get(p.id)) + (typeof get(p.id) === 'number' ? p.unit || '' : '')}</Label>
        <Glyph name='more' size={12} color={c().text} />
      </View>
    </Row>
  );
}
export function Field(p: { id: string; name: string; width?: number; min?: number; max?: number }) {
  const numeric = p.min !== undefined;
  const value = signal(String(get(p.id)));
  let lastStored = String(get(p.id));
  effect(() => {
    const current = String(get(p.id));
    if (current !== lastStored) {
      lastStored = current;
      value.set(current);
    }
  });
  function commit() {
    if (numeric) {
      const n = Math.round(Number(value()));
      if (!Number.isFinite(n)) {
        value.set(String(get(p.id)));
        return;
      }
      set(p.id, Math.min(p.max || 9999, Math.max(p.min || 0, n)));
    } else if (value().trim()) set(p.id, value().trim());
    value.set(String(get(p.id)));
  }
  return (
    <Input
      accessibilityLabel={p.name}
      value={value()}
      onChange={(e) => value.set(e.value)}
      onSubmit={commit}
      onBlur={commit}
      style={{
        width: p.width || Math.max(68, Math.ceil(38 * fontScale() + 20)),
        height: Math.max(28, Math.ceil(18 * fontScale() + 8)),
        borderRadius: 8,
        backgroundColor: c().field,
        borderWidth: 0.6,
        borderColor: c().line,
        paddingHorizontal: 9,
        fontSize: 13,
        color: c().text,
      }}
    />
  );
}
export function Folder(p: { id: string; fallback: string }) {
  return (
    <Row label='保存位置' last>
      <Glyph name='folder' size={15} color={c().blue} />
      <View style={{ maxWidth: 270, overflow: 'hidden' }}>
        <Text style={{ numberOfLines: 1, color: c().muted, fontSize: 12 }}>
          {String(get(p.id) || p.fallback)}
        </Text>
      </View>
      <Button title='打开' small press={() => run('folder', p.id)} />
      <Button title='重置' small press={() => set(p.id, '')} />
      <Button
        title='选择路径…'
        small
        press={async () => {
          try {
            const path = await FileDialog.openFolder({ title: '选择保存位置' });
            if (path) set(p.id, path);
          } catch {
            note('无法访问所选文件夹');
          }
        }}
      />
    </Row>
  );
}
export function Shortcut(p: { index: number; local?: boolean; last?: boolean; actions?: JSX.Element }) {
  let ref: ViewRef | undefined;
  const selecting = signal(false);
  const [cmd, label] = p.local ? ['', toolNames[p.index]] : actions[p.index];
  const field = p.local ? 'tool_' + p.index : 'key_' + cmd;
  const assigned = () => String(get(field) || '');
  const actual = () => activeKeys()[cmd];
  const alternate = () =>
    !p.local && !!assigned() && enabled('keys') && actual() !== undefined && actual() !== assigned();
  function capture(e: KeyEvent) {
    if (!selecting()) return;
    if (e.key === 'Escape') {
      selecting.set(false);
      return;
    }
    if (e.key === 'Backspace' || e.key === 'Delete') {
      set(field, '');
      selecting.set(false);
      return;
    }
    const key = (e.code || e.key).replace(/^(Key|Digit)/, '').toLowerCase();
    if (!/^[a-z0-9]$/.test(key)) return;
    const m = e.modifiers;
    const prefix = (m.control ? 'ctrl+' : '') + (m.alt ? 'alt+' : '') + (m.shift ? 'shift+' : '') +
      (m.platform ? 'cmd+' : '');
    if (!p.local && (!prefix || prefix === 'shift+')) {
      note('请同时按住 ⌘、⌃ 或 ⌥');
      return;
    }
    const shortcut = p.local ? key : prefix + key;
    const others = p.local ? annotation.map((_, i) => 'tool_' + i) : actions.map((a) => 'key_' + a[0]);
    const taken = others.find((k) => k !== field && get(k) === shortcut);
    if (taken) {
      apply({ [taken]: assigned(), [field]: shortcut });
      note('快捷键已互换');
    } else set(field, shortcut);
    selecting.set(false);
  }
  return (
    <Row label={label} symbol={cmd || undefined} last={p.last} dragId={p.local ? p.index : undefined}>
      {p.actions}
      {alternate() && (
        <Label muted size={11}>
          {actual() ? '临时使用 ' + labelKey(actual()) : '快捷键被占用'}
        </Label>
      )}
      {p.local && p.index >= shortcuts.length
        ? (
          <View style={{ width: 42, alignItems: 'center' }}>
            <Label size={12.5} muted>{fixedKeys[p.index - shortcuts.length]}</Label>
          </View>
        )
        : (
          <View
            role='button'
            accessibilityLabel={'更改' + label + '快捷键'}
            focusable
            ref={(v) => {
              ref = v;
            }}
            captureKeys={selecting() ? 'all' : 'none'}
            onBlur={() => selecting.set(false)}
            onPress={() => {
              ref?.focus();
              selecting.set(true);
            }}
            onKeyDown={capture}
            style={{
              minHeight: 26,
              paddingVertical: 3,
              minWidth: selecting() || !assigned() ? 104 : p.local ? 42 : 72,
              paddingHorizontal: 10,
              justifyContent: 'center',
              alignItems: 'center',
              backgroundColor: selecting() ? c().hint : c().key,
              boxShadow: c().shadow,
              borderWidth: selecting() ? 1.5 : 0.7,
              borderColor: selecting() ? c().blue : c().line,
              borderRadius: 8,
            }}
            accessibilityValue={{ text: selecting() ? '正在录制' : labelKey(assigned()) || '未设置' }}
            hoverStyle={{ borderColor: c().blue }}
            activeStyle={pressed()}
            focusStyle={focus()}
          >
            <Label size={12.5} strong>
              {selecting() ? '按下快捷键…' : (labelKey(assigned()) || '录制快捷键')}
            </Label>
          </View>
        )}
      {!p.local && (
        <View
          role='button'
          accessibilityLabel={'执行' + label}
          tooltip={
            <Tooltip
              delay={400}
              style={{ ...material('notice'), borderRadius: 12, paddingHorizontal: 11, paddingVertical: 6 }}
            >
              <Label size={12}>{'执行' + label}</Label>
            </Tooltip>
          }
          focusable={!unavailable(cmd)}
          accessibilityState={{ disabled: unavailable(cmd) }}
          onPress={unavailable(cmd) ? undefined : () => run(cmd)}
          hitSlop={3}
          activeStyle={pressed()}
          focusStyle={focus()}
          hoverStyle={{ backgroundColor: c().selected }}
          style={{
            opacity: unavailable(cmd) ? 0.48 : 1,
            height: 27,
            width: 27,
            borderRadius: 14,
            backgroundColor: c().hint,
            alignItems: 'center',
            justifyContent: 'center',
            paddingLeft: 1,
          }}
        >
          <Glyph name='run' size={11} color={c().blue} />
        </View>
      )}
    </Row>
  );
}
export function KeyGroup(p: { indices: number[]; name?: string }) {
  return (
    <Group name={p.name || '快捷键'}>
      {p.indices.map((value, i) => <Shortcut index={value} last={i === p.indices.length - 1} />)}
    </Group>
  );
}
export function ToolKeys() {
  const hover = signal(-1);
  return (
    <Group
      name='工具与快捷键'
      hint='拖动名称排序，点按键位改键，退格键清除。隐藏工具后快捷键仍可用。放大镜和清空仅用于录屏标注。'
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          minHeight: 42,
          paddingLeft: 26,
          gap: 12,
          borderBottomWidth: 0.5,
          borderColor: c().separator,
        }}
      >
        <View style={{ flex: 1 }}>
          <Label muted size={12}>工具</Label>
        </View>
        <Button
          title='重置工具栏'
          small
          press={() =>
            apply(
              Object.fromEntries(
                Object.entries(defaults).filter(([k]) => k.startsWith('visible_') || k === 'toolOrder'),
              ),
            )}
        />
        <Button
          title='重置标注快捷键'
          small
          press={() =>
            apply(Object.fromEntries(Object.entries(defaults).filter(([k]) => k.startsWith('tool_'))))}
        />
        <Label muted size={12}>显示</Label>
        <Label muted size={12}>快捷键</Label>
      </View>
      {toolOrder().map((id, pos) => (
        <View
          testID={'tool-row-' + id}
          style={{
            flexDirection: 'row',
            alignItems: 'center',
            gap: 10,
            borderTopWidth: 1,
            borderColor: hover() === id ? c().blue : 'transparent',
          }}
          canDrop={(v) => typeof v === 'number' && v !== id && toolOrder().includes(v)}
          onDragEnter={() => hover.set(id)}
          onDragLeave={() => hover.set(-1)}
          onDrop={(e) => {
            hover.set(-1);
            moveTool(Number(e.value), toolOrder().indexOf(id));
          }}
        >
          <View
            dragValue={id}
            accessibilityLabel={'拖动' + toolNames[id]}
            style={{ width: 18, alignItems: 'center', height: 38, justifyContent: 'center' }}
          >
            <Glyph name='handle' size={14} />
          </View>
          <View style={{ flex: 1 }}>
            <Shortcut
              local
              index={id}
              last={pos === toolNames.length - 1}
              actions={
                <View style={{ flexDirection: 'row', gap: 7, alignItems: 'center' }}>
                  {[-1, 1].map((delta) => (
                    <View
                      role='button'
                      focusable
                      onPress={() => moveTool(id, toolOrder().indexOf(id) + delta)}
                      accessibilityLabel={(delta < 0 ? '上移' : '下移') + toolNames[id]}
                      hoverStyle={{ backgroundColor: c().hover }}
                      focusStyle={focus()}
                      style={{
                        width: 24,
                        height: 24,
                        borderRadius: 6,
                        alignItems: 'center',
                        justifyContent: 'center',
                        opacity: pos + delta < 0 || pos + delta >= toolNames.length ? 0.25 : 1,
                      }}
                    >
                      <Glyph name={delta < 0 ? 'up' : 'down'} size={11} />
                    </View>
                  ))}
                  <Toggle
                    name={'显示' + toolNames[id]}
                    on={enabled('visible_' + id)}
                    press={() => set('visible_' + id, !enabled('visible_' + id))}
                  />
                </View>
              }
            />
          </View>
        </View>
      ))}
    </Group>
  );
}

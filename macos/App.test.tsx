import { expect, open, test } from 'nsh/test';

test('截图偏好和保存动作可切换', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  expect(app.texts()).toContain('截图快捷键');
  await app.press('保存 & 动作');
  expect(app.texts()).toContain('图片格式');
  await app.press('带壳截图');
  expect(app.texts()).toContain('外壳模型');
});
test('侧栏进入每个工具的设置', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  for (
    const [page, content] of [
      ['标注', '默认颜色'],
      ['取色', '拷贝预览'],
      ['贴图', '贴图外观'],
      ['录屏', '录制选项'],
      ['录音', '录音设置'],
      ['OCR', '文字识别'],
      ['截图翻译', '翻译服务'],
      ['截图历史', '保留时间'],
      ['通用', '开机自启动'],
      ['通用', '退出 MyShot'],
      ['学习', '上次选区'],
    ]
  ) {
    await app.press(page);
    expect(app.texts().join(' ')).toContain(content);
  }
});

test('步骤标注的默认样式、快捷键与操作说明一致', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.press('标注');
  await app.press('矩形使用圆角');
  const settings = JSON.parse(app.storage()['preferences-v1']);
  expect(settings.stepMode).toBe('水滴形');
  expect(settings.tool_7).toBe('8');
  expect(settings.tool_13).toBe('s');
  expect(settings.tool_14).toBe('h');
  await app.press('学习');
  const guide = app.texts().join(' ');
  expect(guide).toContain('双击序号或文字可修改');
  expect(guide).toContain('拖序号后可继续输入');
  expect(guide).toContain('拖说明可单独调整文字位置');
  expect(guide).toContain('拼接预览和新增像素');
});

test('数值钳制和开关持久化', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.clear('宽度');
  await app.type('宽度', '6');
  await app.submit('宽度');
  expect(app.value('宽度')).toBe('8');
  await app.press('显示辅助十字线');
  const saved = JSON.parse(app.storage()['preferences-v1']);
  expect(saved.width).toBe(8);
  expect(saved.cross).toBe(false);
  expect(saved.history).toBe(false);
});

test('视频、GIF 和录音的选项各自保存', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.press('录屏');
  expect(app.texts()).toContain('试试点击高亮');
  expect(app.texts()).toContain('打开录制恢复文件夹');
  await app.press('显示修饰键');
  await app.press('录制系统声音');
  await app.press('录音');
  expect(app.texts().join(' ')).toContain('AIFF');
  await app.press('转为单声道');
  await app.press('录制麦克风');
  const saved = JSON.parse(app.storage()['preferences-v1']);
  expect(saved.modifiers).toBe(true);
  expect(saved.systemAudio).toBe(true);
  expect(saved.audioSystem).toBe(false);
  expect(saved.audioMic).toBe(false);
  expect(saved.audioFormat).toBe('M4A');
  expect(saved.audioMono).toBe(true);
  expect(saved.audioVolume).toBe(100);
  expect(saved.gifFPS).toBe(10);
  expect(saved.fps).toBe(30);
});

test('复制和保存分别联动，关闭双击动作不会丢掉其他截图参数', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.press('双击选区执行操作');
  expect(app.texts().includes('双击鼠标左键')).toBe(false);
  await app.press('截图包含鼠标指针');
  await app.press('保存 & 动作');
  await app.press('保存时选择路径');
  await app.press('复制到剪贴板时同时保存到本地');
  await app.press('保存文件时同时复制到剪贴板');
  await app.press('增加圆角');
  await app.press('添加阴影');
  await app.press('偏好设置');
  const state = JSON.parse(app.storage()['preferences-v1']);
  expect(state.doubleCopy).toBe(false);
  expect(state.cursor && state.askSave && state.copySave && state.saveCopy).toBe(true);
  expect(state.rounded || state.shadow).toBe(false);
  expect(state.doubleAction).toBe('复制到剪贴板');
});

test('取色模板自定义、HEX 前缀和还原格式', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.press('取色');
  await app.clear('颜色模板');
  await app.type('颜色模板', '_R/_G/_B {hex}');
  await app.submit('颜色模板');
  expect(app.texts()).toContain('0/122/255 #007AFF');
  await app.press('添加 # 前缀');
  expect(app.texts()).toContain('0/122/255 007AFF');
  await app.press('重置格式');
  expect(app.value('颜色模板')).toContain('colorWithRed:_R');
  expect(JSON.parse(app.storage()['preferences-v1']).hash).toBe(false);
});

test('贴图重置恢复外观与行为，保留独立的截图和历史选项', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.press('截图时播放音效');
  await app.press('截图历史');
  await app.press('自动保存截图副本');
  await app.press('贴图');
  for (const name of ['贴图使用圆角', '显示贴图操作按钮', '双击贴图关闭', '在所有桌面显示新贴图',
    '贴图标注时更新原贴图', '从访达或 Dock 打开的图片进入深度编辑']) await app.press(name);
  const changed = JSON.parse(app.storage()['preferences-v1']);
  expect(changed.pinRounded || changed.pinButtons || changed.pinDouble || changed.pinAll || changed.pinUpdate).toBe(false);
  expect(changed.openInEditor).toBe(true);
  await app.press('重置贴图设置');
  const reset = JSON.parse(app.storage()['preferences-v1']);
  expect(reset.pinRounded && reset.pinButtons && reset.pinDouble && reset.pinAll && reset.pinUpdate).toBe(true);
  expect(reset.openInEditor || reset.sound).toBe(false);
  expect(reset.history).toBe(true);
});

test('录屏时长上限与 OCR 连续、直接拷贝和二维码开关可单独设置', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700 });
  await app.press('录屏');
  await app.clear('时长');
  await app.type('时长', '9999');
  await app.submit('时长');
  await app.press('记住上次的录制区域');
  await app.press('OCR');
  await app.press('不打开窗口，直接拷贝识别结果');
  await app.press('连续识别');
  await app.press('优先识别二维码');
  const saved = JSON.parse(app.storage()['preferences-v1']);
  expect(saved.maxTime).toBe(1440);
  expect(saved.remember && saved.ocrDirect && saved.continuous).toBe(true);
  expect(saved.qr || saved.ocrCopy || saved.fixedOCR).toBe(false);
});

test('贴图、拼接长图和连续识别说明随对应设置显示', async () => {
  const app = await open('./tests/Appearance.tsx', { width: 840, height: 540, platform: 'macos' });
  await app.press('贴图');
  expect(app.texts().join(' ')).toContain('同步更新对应的图库副本，不会增加张数');
  await app.press('OCR');
  const guide = app.texts().join(' ');
  expect(guide).toContain('拼接的长图始终在本机识别');
  expect(guide).toContain('使用截图翻译后重新开始');
  await app.press('截图翻译');
  for (const label of ['原文语言', '译文语言', '云端和网页翻译在确认后发送文字']) {
    expect(app.texts().join(' ')).toContain(label);
  }
});

test('侧栏不画竖线，底部检查权限进入通用页，退出只保留在正文', async () => {
  const app = await open('./tests/Appearance.tsx', { width: 900, height: 700, platform: 'macos' });
  const sidebar = 'id:settings-sidebar';
  const permission = 'role:button[检查屏幕录制权限]';
  const quit = 'role:button[退出 MyShot]';
  for (const theme of ['light', 'dark'] as const) {
    await app.setColorScheme(theme);
    expect(app.viewStyle(sidebar)?.borderWidths?.[1] ?? 0).toBe(0);
    expect(app.count(quit)).toBe(0);
    expect(app.layout(permission)?.width).toBe(app.layout('role:button[截图]')?.width);
    await app.press(permission);
    expect(app.accessibility('role:button[通用]')?.selected).toBe(true);
    expect(app.count(quit)).toBe(1);
    expect(app.texts().join(' ')).not.toContain('侧边栏底部退出');
    await app.press('截图');
  }
});

test('Dock 默认显示，切换图标和收起侧栏不改变页签', async () => {
  const app = await open('./tests/Appearance.tsx', { width: 900, height: 700, platform: 'macos' });
  await app.press('通用');
  const dock = 'role:switch[在 Dock 中显示图标]';
  expect(app.accessibility(dock)?.checked).toBe('true');
  expect(app.layout('id:settings-sidebar')?.x).toBe(0);
  expect(app.layout('id:settings-sidebar')?.height).toBe(700);
  await app.press(dock);
  await app.press('隐藏侧边栏');
  expect(JSON.parse(app.storage()['preferences-v1']).showDock).toBe(false);
  expect(app.layout('id:settings-scroll')?.width === 840).toBe(true);
  await app.press('显示侧边栏');
  await app.press(dock);
  expect(app.accessibility('role:button[通用]')?.selected).toBe(true);
  expect(JSON.parse(app.storage()['preferences-v1']).showDock).toBe(true);
});
test('拖动工具排序、隐藏和恢复时保留独立键位', async () => {
  const app = await open('./tests/Appearance.tsx', { width: 900, height: 700, platform: 'macos' });
  await app.press('标注');
  await app.drag('拖动矩形', 'id:tool-row-2');
  await app.press('显示矩形');
  const settings = JSON.parse(app.storage()['preferences-v1']);
  expect(settings.toolOrder.split(',').length).toBe(30);
  expect(settings.toolOrder.startsWith('1,2,0,')).toBe(true);
  expect(settings.visible_0).toBe(false);
  expect(settings.tool_0).toBe('1');
  await app.press('重置工具栏');
  const reset = JSON.parse(app.storage()['preferences-v1']);
  expect(reset.visible_0).toBe(true);
  expect(reset.toolOrder.startsWith('0,1,2,')).toBe(true);
});
test('OCR、翻译和截图历史使用独立的本地设置', async () => {
  const app = await open('./tests/Appearance.tsx', { width: 900, height: 700, platform: 'macos' });
  await app.press('OCR');
  await app.press('固定区域');
  await app.press('智能合段');
  await app.press('截图翻译');
  await app.press('翻译前合并段落内的换行');
  const saved = JSON.parse(app.storage()['preferences-v1']);
  expect(saved.fixedOCR).toBe(true);
  expect(saved.smartJoin).toBe(true);
  expect(saved.translationJoin).toBe(false);
  expect(saved.recognizer).toBe('Apple Vision');
  expect(saved.translation).toBe('Apple 翻译');
  expect(saved.target).toBe('自动');
  expect(saved.history).toBe(false);
  expect(saved.key_area).toBe('ctrl+a');
});

test('深色模式可以进入快捷键录制，切页不覆盖原键', async () => {
  const app = await open('./App.tsx', { width: 900, height: 700, colorScheme: 'dark' });
  await app.press('标注');
  await app.press('更改矩形快捷键');
  expect(app.texts()).toContain('按下快捷键…');
  await app.press('截图');
  await app.press('标注');
  expect(app.texts()).toContain('1');
});

test('最小窗口能直接访问全部侧栏入口，页签切换回到顶部', async () => {
  const app = await open('./tests/Appearance.tsx', { width: 840, height: 540, platform: 'macos' });
  for (
    const label of [
      '截图',
      '标注',
      '取色',
      '贴图',
      '录屏',
      '录音',
      'OCR',
      '截图翻译',
      '截图历史',
      '通用',
      '学习',
      '检查屏幕录制权限',
    ]
  ) {
    expect(app.layout(`role:button[${label}]`)?.clipped).toBe(false);
  }
  await app.scroll('id:settings-scroll', 380);
  expect(app.layout('更改选择区域截图快捷键')?.clipped).toBe(true);
  await app.press('保存 & 动作');
  expect(app.layout('图片格式')?.clipped).toBe(false);
  await app.press('带壳截图');
  expect(app.layout('选择外壳…')?.clipped).toBe(false);
  expect(app.accessibility('role:button[带壳截图]')?.selected).toBe(true);
  await app.press('偏好设置');
  expect(app.layout('更改选择区域截图快捷键')?.clipped).toBe(false);
});

test('大字号下的标题、标签和操作按钮互不遮挡', async () => {
  const app = await open('./tests/Glass.tsx', { width: 840, height: 540, fontScale: 1.5, platform: 'macos' });
  const action = app.layout('role:button[选择区域截图]')!;
  const first = app.layout('偏好设置')!;
  const last = app.layout('保存 & 动作')!;
  const pane = app.layout('id:settings-scroll')!;
  expect(action.y + action.height <= first.y).toBe(true);
  expect(first.x >= pane.x && last.x + last.width <= 840 && last.y + last.height <= pane.y).toBe(true);
  await app.setViewport(1120, 830);
  await app.press('带壳截图');
  expect(app.layout('选择外壳…')?.clipped).toBe(false);
});

test('热切换深浅色保留标签、已选颜色和开关的辅助功能状态', async () => {
  const app = await open('./tests/Appearance.tsx', {
    width: 900,
    height: 700,
    colorScheme: 'light',
    reducedMotion: true,
  });
  const sw = 'role:switch[显示辅助十字线]';
  await app.press(sw);
  expect(app.accessibility(sw)?.checked).toBe('false');
  const light = app.viewStyle('role:button[截图]')?.backgroundColor;
  await app.setColorScheme('dark');
  expect(app.viewStyle('role:button[截图]')?.backgroundColor).not.toBe(light);
  expect(app.accessibility(sw)?.checked).toBe('false');
  await app.press('标注');
  await app.press('蓝色');
  expect(app.accessibility('蓝色')?.selected).toBe(true);
  expect(app.accessibility('红色')?.selected).toBe(false);
  await app.setColorScheme('light');
  expect(app.accessibility('role:button[标注]')?.selected).toBe(true);
  expect(app.accessibility('蓝色')?.value).toBe('#007aff');
  expect(JSON.parse(app.storage()['preferences-v1']).inkColor).toBe('#007aff');
});

test('连续切换分段与开关时采用最后一次输入', async () => {
  const app = await open('./tests/Glass.tsx', { width: 900, height: 700 });
  for (const tab of ['带壳截图', '偏好设置', '保存 & 动作', '偏好设置']) {
    await app.press(`role:button[${tab}]`);
  }
  expect(app.accessibility('role:button[偏好设置]')?.selected).toBe(true);
  const sw = 'role:switch[显示辅助十字线]';
  for (let i = 0; i < 5; i++) await app.press(sw);
  expect(app.accessibility(sw)?.checked).toBe('false');
  expect(app.layout('更改选择区域截图快捷键')?.clipped).toBe(false);
});

test('高对比度下保留冲突说明，导出期间禁用重复操作', async () => {
  const app = await open('./tests/LargeText.tsx', { width: 840, height: 540, platform: 'macos' });
  expect(app.texts()).toContain('临时使用 ⌃⌥A');
  expect(app.texts()).toContain('快捷键被占用');
  expect(app.layout('检查屏幕录制权限')?.height).toBe(34);
  await app.press('录音');
  expect(app.accessibility('role:button[正在导出…]')?.disabled).toBe(true);
  expect(app.accessibility('执行打开录音窗口 / 停止录音')?.disabled).toBe(true);
  await app.press('录屏');
  expect(app.accessibility('role:button[正在导出…]')?.disabled).toBe(true);
  expect(app.accessibility('role:button[录制 GIF]')?.disabled).toBe(true);
});

import { expect, open, test } from 'nsh/test';

for (const platform of ['windows', 'linux'] as const) {
  test(`${platform} 启动面板、延时和可见性`, async () => {
    const app = await open('./App.tsx', { width: 562, height: 520, platform });
    expect(app.texts()).toContain('MyShot');
    for (const name of ['区域截图', '全屏截图', '滚动长截图', '打开图片', '粘贴图片', '录制 GIF']) {
      expect(app.texts()).toContain(name);
      expect((app.layout(`role:button[${name}]`)?.width ?? 0) > 205).toBe(true);
    }
    await app.press('3 秒');
    await app.press('截图时隐藏本窗口');
    const saved = JSON.parse(app.storage()['desktop']);
    expect(saved.delay).toBe(3);
    expect(saved.hide).toBe(true);
    await app.press('立即');
    await app.press('截图时隐藏本窗口');
    expect(JSON.parse(app.storage()['desktop']).hide).toBe(false);
    expect(JSON.parse(app.storage()['desktop']).delay).toBe(0);
  });
}

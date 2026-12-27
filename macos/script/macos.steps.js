await app.press('标注');
await app.press('更改矩形快捷键');
await app.keyboard.press('2');
const saved = JSON.parse(app.storage()['preferences-v1']);
if (saved.tool_0 !== '2' || saved.tool_1 !== '1') throw new Error('快捷键没有互换');
await app.press('更改矩形快捷键');
await app.keyboard.press('escape');
if (app.texts().includes('按下快捷键…')) throw new Error('Esc 没有停止录制快捷键');
await app.press('截图');
await app.press('更改选择区域截图快捷键');
await app.keyboard.press('ctrl+shift+j');
if (JSON.parse(app.storage()['preferences-v1']).key_area !== 'ctrl+shift+j') {
  throw new Error('组合键录制失败');
}
await app.press('通用');
await app.press('重置快捷键');
const reset = JSON.parse(app.storage()['preferences-v1']);
if (reset.key_area !== 'ctrl+a' || reset.tool_0 !== '1') throw new Error('重置快捷键失败');

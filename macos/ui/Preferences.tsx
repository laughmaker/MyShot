import { fontScale, Scroll, type ScrollRef, Text, View, windowSize } from 'nsh';
import { TitleBar } from 'nsh/base';
import { isAvailable } from 'nsh/desktop';
import {
  apply,
  changeLogin,
  defaults,
  display,
  enabled,
  get,
  historyUsage,
  login,
  page,
  permissions,
  ready,
  recording,
  resetList,
  run,
  set,
  sidebarVisible,
  status,
  subpage,
  toggleSidebar,
} from './model';
import {
  Button,
  Check,
  Choice,
  Field,
  Folder,
  Group,
  KeyGroup,
  Label,
  Row,
  Toggle,
  ToolKeys,
} from './Controls';
import { c, focus, followX, Glyph, material, pressed, solid } from './Design';
const pages = [
  ['通用', 'gear'],
  ['截图', 'area'],
  ['标注', 'ink'],
  ['取色', 'picker'],
  ['贴图', 'paste'],
  ['录屏', 'movie'],
  ['录音', 'audio'],
  ['OCR', 'ocr'],
  ['截图翻译', 'translate'],
  ['截图历史', 'history'],
  ['学习', 'learn'],
] as const;
const primary: Record<string, [string, string]> = {
  '截图': ['选择区域截图', 'area'],
  '带壳截图': ['选择外壳…', 'shell'],
  '标注': ['打开图片…', 'edit'],
  '贴图': ['打开贴图库', 'library'],
  '取色': ['开始取色', 'color'],
  '录屏': ['开始 / 停止录屏', 'record'],
  '录音': ['打开录音窗口', 'audio'],
  'OCR': ['识别文字', 'ocr'],
  '截图翻译': ['截图翻译', 'translate'],
  '截图历史': ['打开截图历史…', 'history'],
  '学习': ['试用标注', 'example'],
};
const tabs = ['偏好设置', '带壳截图', '保存 & 动作'];
const saveOptions = ['保存至剪贴板', '保存至本地', '保存至本地和剪贴板'];
const times = Array.from({ length: 21 }, (_, i) => i);
function Segments(p: { select: (tab: string) => void }) {
  const step = () => Math.round(91 * Math.min(1.7, Math.max(1, fontScale())));
  const height = () => Math.max(28, Math.ceil(20 * fontScale()));
  const slider = followX(() => tabs.indexOf(subpage()) * step());
  return (
    <View
      style={{
        backgroundColor: solid() ? c().field : c().hover,
        flexShrink: 0,
        flexDirection: 'row',
        padding: 3,
        borderRadius: 19,
        alignItems: 'center',
      }}
    >
      <View
        style={{
          ...material('segments'),
          position: 'absolute',
          top: 0,
          bottom: 0,
          left: 0,
          right: 0,
          pointerEvents: 'none',
          borderRadius: 19,
        }}
      />
      <View
        style={{
          position: 'absolute',
          left: 3,
          top: 3,
          height: height(),
          width: step(),
          backgroundColor: c().control,
          boxShadow: c().shadow,
          borderRadius: height() / 2,
          transform: slider,
          pointerEvents: 'none',
          borderColor: c().edge,
          borderWidth: 0.5,
        }}
      />
      {tabs.map((t) => (
        <View
          role='button'
          accessibilityLabel={t}
          accessibilityState={{ selected: subpage() === t }}
          focusable
          onPress={() => p.select(t)}
          style={{
            alignItems: 'center',
            justifyContent: 'center',
            height: height(),
            width: step(),
            borderRadius: height() / 2,
          }}
          hoverStyle={{ backgroundColor: subpage() === t ? 'transparent' : c().hover }}
          focusStyle={focus()}
          activeStyle={{ backgroundColor: c().pressed }}
        >
          <Label size={12.5} strong={subpage() === t}>{t}</Label>
        </View>
      ))}
    </View>
  );
}
function Capture() {
  return (
    <View>
      {subpage() === tabs[0] && (
        <View>
          <KeyGroup indices={[0, 1, 2, 3, 4, 5]} name='截图快捷键' />
          <Group name='截图设置'>
            <Row label='预设区域尺寸'>
              <Field id='width' name='宽度' min={8} />
              <Label muted>×</Label>
              <Field id='height' name='高度' min={8} />
              <Label muted>pt</Label>
            </Row>
            <Choice label='延时全屏截图' id='delay' list={times} unit=' 秒' />
            <Check id='cross' label='显示辅助十字线' />
            <Check id='cursor' label='截图包含鼠标指针' />
            <Check id='sound' label='截图时播放音效' />
            <Check id='rightExit' label='右键点击退出截图' />
            <Check id='doubleCopy' label='双击选区执行操作' />
            {enabled('doubleCopy') && (
              <Choice
                id='doubleAction'
                label='双击鼠标左键'
                list={['复制到剪贴板', '保存至本地', '保存至本地和剪贴板', '另存为', '贴图', '打开编辑器']}
              />
            )}
            <Check id='tips' label='显示截图操作提示' last />
          </Group>
        </View>
      )}
      {subpage() === tabs[1] && (
        <View>
          <KeyGroup indices={[6]} />
          <Group name='带壳截图' hint='29 款设备。电脑外框截取当前屏幕，手机和平板外框可选取本地图片。'>
            <Row label='外壳模型' hint={String(get('shell'))}>
              <Button title='选择设备外框…' press={() => run('shell')} />
            </Row>
            <Choice id='shellDelay' label='倒计时' list={times} unit=' 秒' last />
          </Group>
        </View>
      )}
      {subpage() === tabs[2] && (
        <View>
          <Group name='保存至本地'>
            <Choice id='format' label='图片格式' list={['PNG', 'JPG', 'TIFF', 'HEIC']} />
            <Choice id='scale' label='保存质量' list={['高清', '标清']} />
            <Check id='askSave' label='保存时选择路径' />
            <Folder id='saveDir' fallback='桌面' />
          </Group>
          <Group name='截图动作'>
            <Choice id='action' label='直接截图完成后' list={saveOptions} />
            <Choice id='quickAction' label='快速截图完成后' list={saveOptions} />
            <Choice id='copyContent' label='复制为' list={['仅图像', '仅文件', '文件和图像']} />
            <Choice id='copyScale' label='复制质量' list={['高清', '标清']} />
            <Check id='copySave' label='复制到剪贴板时同时保存到本地' />
            <Check id='saveCopy' label='保存文件时同时复制到剪贴板' />
            <Choice id='pinCapture' label='将截图转为贴图时' list={['无额外操作', ...saveOptions]} />
            <Check id='doubleOption' label='双击修饰键保存并打开截图' />
            <Choice id='doubleModifier' label='双击修饰键' list={['Option', 'Command', 'Shift', 'Control']} />
            <Row label='打开方式' hint={String(get('opener') || '预览').split('/').pop()} last>
              <Button small title='使用预览' press={() => set('opener', '')} />
              <Button small title='选择应用…' press={() => run('opener')} />
            </Row>
          </Group>
          <Group name='截图外观'>
            <Check id='rounded' label='增加圆角' />
            <Row label='圆角大小'>
              <Field id='radius' name='圆角大小' min={0} max={100} />
              <Label muted>pt</Label>
            </Row>
            <Check id='shadow' label='添加阴影' />
            <Choice id='shadowColor' label='阴影颜色' list={['黑色', '白色']} />
            <Row label='阴影大小' last>
              <Field id='shadowSize' name='阴影大小' min={0} max={80} />
              <Label muted>pt</Label>
            </Row>
          </Group>
        </View>
      )}
    </View>
  );
}
function Picker() {
  const format = () =>
    String(get('customColor')).replace(/_R|\{r\}/g, '0').replace(/_G|\{g\}/g, '122').replace(
      /_B|\{b\}/g,
      '255',
    ).replace(/\{hex\}/g, (enabled('hash') ? '#' : '') + '007AFF');
  return (
    <View>
      <Group name='拷贝颜色' hint='截图框选前，将光标移到目标颜色上，按下对应按键。'>
        <Row label='RGB'>
          <Label strong>R</Label>
        </Row>
        <Row label='HEX'>
          <Label strong>H</Label>
        </Row>
        <Row label='自定义格式' hint='使用下方模板' last>
          <Label strong>Z</Label>
        </Row>
      </Group>
      <Group name='取色设置'>
        <Choice
          id='profile'
          label='颜色空间'
          list={['原生', 'sRGB', '普通 RGB', 'Display P3', 'Adobe RGB']}
        />
        <Check id='hash' label='添加 # 前缀' />
        <Row label='自定义格式' hint='_R、_G、_B 或 {r}、{g}、{b}、{hex}'>
          <Field id='customColor' name='颜色模板' width={255} />
        </Row>
        <Row label='拷贝预览' hint={format()} last>
          <Button title='重置格式' small press={() => set('customColor', defaults.customColor)} />
          <View style={{ height: 24, width: 24, borderRadius: 12, backgroundColor: '#007aff' }} />
        </Row>
      </Group>
    </View>
  );
}
function Annotate() {
  return (
    <View>
      <Group name='工具栏'>
        <Check id='showTooltip' label='悬停显示工具提示' />
        <Choice id='tipDelay' label='提示延迟' list={[0, 0.25, 0.5, 1, 1.5, 2]} unit=' 秒' />
        <Check id='expandedTools' label='展开全部标注工具' hint='精简模式将低频操作放入「更多工具」' last />
      </Group>
      <ToolKeys />
      <Group name='深度编辑'>
        <Row label='标注项目' hint='进入编辑器后按 ⇧⌘S 可保留原图、裁剪范围和可编辑标注。' last>
          <Button title='打开项目…' press={() => run('project')} />
        </Row>
      </Group>
      <Group name='标注样式'>
        <Row label='默认颜色'>
          {['#ff3b30', '#ff9500', '#ffcc00', '#34c759', '#007aff', '#af52de', '#111111', '#ffffff'].map(
            (value, i) => (
              <View
                focusable
                focusStyle={focus()}
                activeStyle={pressed()}
                hitSlop={3}
                accessibilityState={{ selected: get('inkColor') === value }}
                onPress={() => set('inkColor', value)}
                role='button'
                accessibilityLabel={['红色', '橙色', '黄色', '绿色', '蓝色', '紫色', '黑色', '白色'][i]}
                accessibilityValue={{ text: value }}
                style={{
                  height: 24,
                  width: 24,
                  borderRadius: 12,
                  alignItems: 'center',
                  justifyContent: 'center',
                  backgroundColor: value,
                  borderColor: get('inkColor') === value ? c().text : c().line,
                  borderWidth: 0.7,
                }}
              >
                {get('inkColor') === value && (
                  <Glyph
                    name='check'
                    size={12}
                    color={['#ff9500', '#ffcc00', '#34c759', '#ffffff'].includes(value) ? '#161618' : '#fff'}
                  />
                )}
              </View>
            ),
          )}
        </Row>
        <Choice id='thickness' label='线宽' list={[1, 2, 3, 4, 5, 6, 8, 10, 12, 16]} unit=' pt' />
        <Check id='lineSnap' label='直线与箭头自动吸附到 45°' />
        <Check id='boxRound' label='矩形使用圆角' />
        <Check id='boxFill' label='实心矩形' />
        <Check id='ovalFill' label='实心椭圆' />
        <Choice id='arrowMode' label='箭头样式' list={['渐宽箭头', '可弯箭头', '等宽箭头', '双向箭头']} />
        <Choice id='penMode' label='画笔效果' list={['纯色', '荧光笔', '马赛克', '高斯模糊']} />
        <Choice id='mosaicMode' label='马赛克模式' list={['马赛克', '高斯模糊']} />
        <Choice id='textMode' label='文字样式' list={['无', '底色', '描边']} />
        <Choice id='stepMode' label='序号样式' list={['水滴形', '圆形']} />
        <Choice id='highlightMode' label='高亮形状' list={['矩形', '椭圆']} />
        <Choice id='maskOpacity' label='遮罩不透明度' unit='%' list={[15, 25, 35, 45, 55, 65, 75, 85]} />
        <Choice id='measureMode' label='测量单位' list={['原图像素', '逻辑点', '角度']} last />
      </Group>
    </View>
  );
}
function Pins() {
  return (
    <View>
      <KeyGroup indices={[7, 8, 9]} />
      <Group name='贴图外观'>
        <Choice id='pinOpacity' label='不透明度' list={[20, 30, 40, 50, 60, 70, 80, 90, 100]} unit='%' />
        <Check id='pinRounded' label='贴图使用圆角' />
        <Choice id='pinRadius' label='圆角大小' list={[0, 4, 6, 8, 12, 16, 24]} unit=' pt' />
        <Check id='pinButtons' label='显示贴图操作按钮' last />
      </Group>
      <Group name='贴图行为'>
        <Check id='pinDouble' label='双击贴图关闭' />
        <Check id='pinAll' label='在所有桌面显示新贴图' />
        <Check id='pinUpdate' label='贴图标注时更新原贴图' hint='同步更新对应的图库副本，不会增加张数。' />
        <Choice id='pinCount' label='贴图库最大数量' list={[3, 5, 10, 20, 50, 100]} />
        <Check id='openInEditor' label='从访达或 Dock 打开的图片进入深度编辑' hint='关闭后将图片贴到桌面' />
        <Row label='贴图设置' last>
          <Button
            title='重置贴图设置'
            press={() =>
              apply(
                Object.fromEntries(
                  Object.entries(defaults).filter(([k]) => k.startsWith('pin') || k === 'openInEditor'),
                ),
              )}
          />
        </Row>
      </Group>
    </View>
  );
}
function Video() {
  return (
    <View>
      <KeyGroup indices={[10, 11, 12]} />
      <Group
        name='录制选项'
        hint='单击窗口可单独录制该窗口和应用声音。拖动框选时录制区域内可见的画面，支持画中画和屏幕标注。'
      >
        <Choice id='recordDelay' label='倒计时' list={times} unit=' 秒' />
        <Choice id='quality' label='录屏清晰度' list={['超清', '高清', '标清']} />
        <Choice id='fps' label='帧率' list={[15, 24, 25, 30, 50, 60]} unit=' FPS' />
        <Check id='recordCursor' label='显示光标' />
        <Check id='clicks' label='显示鼠标点按' hint='独立窗口使用系统点击效果，需要 macOS 15 或更高版本' />
        <Check id='modifiers' label='显示修饰键' hint='在录屏中提示按住的 ⌃ ⌥ ⇧ ⌘，不读取输入的文字' />
        <Check id='mic' label='录制麦克风' />
        <Check id='systemAudio' label='录制系统声音' />
        <Check id='camera' label='摄像头画中画' />
        <Check id='remember' label='记住上次的录制区域' />
        <Row label='录制时长' hint='设为 0 时手动停止' last>
          <Field id='maxTime' name='时长' min={0} max={1440} />
          <Label muted>分钟</Label>
        </Row>
      </Group>
      <Group name='点击高亮样式' hint='用于区域录屏和 GIF。开启标注后，F 放大局部画面，Q 清除全部笔迹。'>
        <Choice id='clickStyle' label='样式' list={['圆环', '实心']} />
        <Choice
          id='clickColor'
          label='颜色'
          list={['强调色', '蓝色', '红色', '绿色', '橙色', '黄色', '紫色', '粉色', '灰色']}
        />
        <Choice id='clickSize' label='大小' list={[20, 30, 40, 50, 60, 80, 100]} unit=' pt' />
        <Check id='clickAnimate' label='动画效果' />
        <Row label='点按预览' hint='只预览当前样式，不会开始录制' last>
          <Button title='试试点击高亮' disabled={!!recording()} press={() => run('previewClick')} />
        </Row>
      </Group>
      <Group name='修饰键提示'>
        <Choice
          id='modifierPosition'
          label='位置'
          list={['左下角', '右下角', '左上角', '右上角', '底部居中']}
        />
        <Choice id='modifierTheme' label='外观' list={['自动', '浅色', '深色']} />
        <Choice id='modifierSize' label='大小' list={[40, 50, 60, 70, 80]} unit='%' />
        <Choice id='modifierDelay' label='延迟消失' list={[0, 1, 2, 3, 5]} unit=' 秒' last />
      </Group>
      <Group name='摄像头画中画'>
        <Choice id='cameraShape' label='形状' list={['圆角矩形', '圆形', '方形', '竖向 5∶7', '矩形']} />
        <Choice id='cameraSize' label='尺寸' list={['小', '中', '大', '特大']} />
        <Check id='cameraMirror' label='水平镜像' last />
      </Group>
      <Group name='录制 GIF'>
        <Check id='gifCursor' label='显示光标' />
        <Check id='gifClicks' label='显示鼠标点按' />
        <Choice id='gifFPS' label='帧率' list={[5, 10, 12, 15, 20, 24, 30]} unit=' FPS' />
        <Choice id='gifScale' label='输出尺寸' list={[25, 50, 75, 100]} unit='%' />
        <Choice id='gifDelay' label='倒计时' list={times} unit=' 秒' />
        <Row label='最长 1 分钟' last>
          <Button title='录制 GIF' disabled={!!recording()} press={() => run('gif')} />
        </Row>
      </Group>
      <Group name='保存'>
        <Choice
          id='afterRecord'
          label='录屏结束后'
          list={['无额外操作', '自动播放', '打开路径', '打开编辑器']}
        />
        <Check id='askVideo' label='录屏结束时选择保存位置' />
        <Folder id='videoDir' fallback='影片' />
      </Group>
      <Group name='录制草稿' hint='取消另存或导出失败时，会保留录屏和录音片段。中断的文件可能不完整。'>
        <Row label='恢复文件夹' last>
          <Button title='打开录制恢复文件夹' press={() => run('drafts')} />
        </Row>
      </Group>
    </View>
  );
}
function Audio() {
  return (
    <View>
      <KeyGroup indices={[13]} />
      <Group name='录音设置' hint='M4A 文件较小，AIFF 和 WAV 保留未压缩的声音，适合后期剪辑。'>
        <Check id='audioMic' label='录制麦克风' />
        <Check id='audioSystem' label='录制系统声音' />
        <Choice id='audioFormat' label='录音格式' list={['M4A', 'AIFF', 'WAV']} />
        <Choice id='audioVolume' label='导出音量' list={[25, 50, 75, 100, 125, 150, 200]} unit='%' />
        <Check id='audioMono' label='转为单声道' hint='将左右声道混合为一个声道，导出时生效。' />
        <Choice id='afterAudio' label='录音结束后' list={['无额外操作', '自动播放', '打开路径']} />
        <Check id='askAudio' label='录音结束时选择保存位置' />
        <Folder id='audioDir' fallback='音乐' />
      </Group>
    </View>
  );
}
function Credentials(p: { id: string }) {
  return (
    <Row label='服务密钥' hint='由系统钥匙串保管，调用时可能产生费用。' last>
      <Button small title='移除…' press={() => run('removeService', String(get(p.id)))} />
      <Button small title='设置密钥…' press={() => run('service', String(get(p.id)))} />
    </Row>
  );
}
const languages = ['自动', '简体中文', '繁體中文', '英语', '日语', '韩语', '法语', '德语', '西班牙语'];
function OCR() {
  return (
    <View>
      <KeyGroup indices={[14]} />
      <Group
        name='识别服务'
        hint='本应用拼接的长图始终在本机识别。普通截图选用云识别时，发送前会请求确认。二维码检测与失败后的重试在本机完成。'
      >
        <Choice
          id='recognizer'
          label='识别引擎'
          list={['Apple Vision', '百度智能云', '腾讯云']}
          last={get('recognizer') === 'Apple Vision'}
        />
        {get('recognizer') !== 'Apple Vision' && <Credentials id='recognizer' />}
      </Group>
      <Group name='文字识别'>
        <Choice
          id='language'
          label='识别语言'
          list={['自动', '简体中文', '繁體中文', '英语', '日语', '韩语', '法语', '德语', '西班牙语']}
        />
        <Check id='qr' label='优先识别二维码' />
        <Check id='smartJoin' label='智能合段' hint='合并段内换行，保留段落和列表' />
        <Check id='joinLines' label='取消换行' />
        <Check id='ocrCopy' label='始终保存到剪贴板' />
        <Check
          id='ocrDirect'
          label='不打开窗口，直接拷贝识别结果'
          hint='仅影响 OCR，连续识别时会拷贝合并后的文字'
        />
        <Check id='continuous' label='连续识别' hint='只合并连续的 OCR 结果。使用截图翻译后重新开始。' />
        <Check id='fixedOCR' label='固定区域' hint='同一次运行中，沿用上次框选的 OCR 区域。' />
        <Row label='识别区域' last>
          <Button title='下次重新框选' press={() => run('resetRegion')} />
        </Row>
      </Group>
    </View>
  );
}
function Translate() {
  return (
    <View>
      <KeyGroup indices={[15]} />
      <Group
        name='翻译服务'
        hint='Apple 翻译使用本机语言包。云端和网页翻译在确认后发送文字。原位翻译始终使用 Apple 翻译。'
      >
        <Choice
          label='翻译方式'
          id='translation'
          list={['Apple 翻译', 'Google Cloud', 'DeepL API', 'Google 翻译网页', '百度翻译网页', 'DeepL 网页']}
          last={!['Google Cloud', 'DeepL API'].includes(String(get('translation')))}
        />
        {['Google Cloud', 'DeepL API'].includes(String(get('translation'))) && (
          <Credentials id='translation' />
        )}
      </Group>
      <Group
        name='语言和结果'
        hint='自动模式将中文译为英语，其他语言译为简体中文。可以在结果窗口切换目标语言。'
      >
        <Choice id='sourceLanguage' label='原文语言' list={languages} />
        <Choice id='target' label='译文语言' list={languages} />
        <Check id='translationJoin' label='翻译前合并段落内的换行' />
        <Choice id='translateAction' label='收到译文后' list={['仅显示', '拷贝原文', '拷贝译文']} last />
      </Group>
    </View>
  );
}
function History() {
  if (isAvailable) run('historyUsage');
  return (
    <View>
      <Group name='截图历史' hint='历史记录仅保存在本机。超出保留时间或容量上限后，自动删除最早的副本。'>
        <Row label='自动保存截图副本'>
          <Toggle
            name='自动保存截图副本'
            on={enabled('history')}
            press={() => {
              if (isAvailable && enabled('history')) run('disableHistory');
              else set('history', !enabled('history'));
            }}
          />
        </Row>
        <Row label='空间用量'>
          <Label muted>{historyUsage() || '正在计算…'}</Label>
          <Button title='刷新' small press={() => run('historyUsage')} />
        </Row>
        <Choice id='historyDays' label='保留时间' list={[1, 3, 7, 14, 30, 90, '永久']} unit=' 天' />
        <Choice id='historyMB' label='容量上限' list={[128, 256, 512, 1024, 2048, 4096]} unit=' MB' />
        <Choice id='historyFormat' label='副本格式' list={['PNG', 'HEIC']} />
        <Row label='管理本地副本' last>
          <Button destructive title='清空历史…' press={() => run('clearHistory')} />
          <Button title='打开历史文件夹' press={() => run('historyFolder')} />
        </Row>
      </Group>
    </View>
  );
}
function General() {
  return (
    <View>
      <Group name='启动与显示'>
        <Row label='开机自启动'>
          <Toggle name='开机自启动' on={login()} press={changeLogin} />
        </Row>
        <Check
          id='showDock'
          label='在 Dock 中显示图标'
          hint='关闭后进入菜单栏模式。可从侧边栏底部退出应用。'
        />
        <Check id='showTray' label='显示菜单栏图标' hint='隐藏后可从「应用程序」重新打开设置' />
        <Check id='keys' label='启用全局快捷键' last />
      </Group>
      <Group
        name='系统权限'
        hint='遇到权限问题时，请在系统设置的「隐私与安全性」中允许 MyShot，随后重新打开应用。'
      >
        {[['screen', '屏幕与系统音频录制'], ['mic', '麦克风'], ['camera', '摄像头'], [
          'access',
          '辅助功能（自动滚动、选元素）',
        ]].map(([key, label], i) => (
          <Row label={label} last={i === 3}>
            <Label muted>{permissions()[key] ? '已授权' : '未授权'}</Label>
            <Button
              small
              title={permissions()[key] ? '检查' : '请求授权'}
              press={() => run('permission', key)}
            />
          </Row>
        ))}
      </Group>
      <Group name='快捷键'>
        <Row label='发生冲突时尝试 ⌃⌥ 组合键' hint='退出占用快捷键的应用后，可重新注册。' last>
          <Button title='重新注册' press={() => apply({ keys: true })} />
          <Button
            title='重置快捷键'
            press={() =>
              apply(Object.fromEntries(Object.entries(defaults).filter(([k]) => /^key_|^tool_/.test(k))))}
          />
        </Row>
        <Row label='截图快捷键'>
          <Button title='重置全局快捷键' press={() => resetList('key_')} />
        </Row>
        <Row label='恢复默认设置' hint='保留已保存的图片与录制文件' last>
          <Button title='恢复默认设置…' press={() => run('reset')} />
        </Row>
      </Group>
      <Group name='MyShot'>
        <Row label='版本 0.4.2' last>
          <Button title='退出 MyShot' symbol='quit' press={() => run('quit')} />
        </Row>
      </Group>
    </View>
  );
}
function Learn() {
  return (
    <View>
      <Group name='区域截图'>
        {[
          ['拖动', '框选区域，拖动边缘可微调'],
          ['单击窗口', '选择窗口，按住 ⇧ 可多选，滚轮切换层级'],
          ['按住 ⌥ 再单击', '选取光标下的控件，需要辅助功能权限。取不到边界时选择窗口。'],
          ['框选前或拖动时按 0–6', '自由、正方形、4∶3、3∶2、16∶9、9∶16、3∶4'],
          ['测量时按 ⌥ / ⇧', '每 15° / 45° 吸附，点选区上方尺寸可输入宽高'],
          ['F / D', '全屏 / 上次选区'],
          ['1 – 9、0', '选择画图、文字、高亮与测量工具'],
          ['7 / ⇧ 回车', '在选区内输入文字，换行后按回车完成，双击可修改'],
          ['8', '点按添加步骤，直接输入说明，回车完成。双击序号或文字可修改'],
          ['拖动已有标注', '拖序号后可继续输入，拖说明可单独调整文字位置'],
          ['R / H / Z', '框选前，复制 RGB、HEX 或自定义色值'],
          ['S / H', '纵向或横向滚动，查看旁边的拼接预览和新增像素'],
          ['T / O / L', '贴图、识字、原位翻译'],
          ['K / X / R', '框选主体、擦除内容、去水印，Esc 返回标注'],
          ['E / ⇧⌘S', '长截图进入标注 / 在编辑器中存储项目'],
          ['⌘+ / ⌘−', '编辑器放大或缩小，双指滚动平移'],
          ['⌘0 / ⌘9', '实际大小 / 适应窗口'],
          ['编辑器 → 更多工具', '添加图片与排版、设置画布背景和输出尺寸，或合并标注'],
          ['⌘V', '在编辑器内粘贴图片，可拖动排版和缩放'],
          ['G', '调整 GIF 选项，开始录制前可返回标注'],
          ['⌘ Z / ⇧ ⌘ Z', '撤销 / 重做'],
          ['空格 / 回车', '保存到本地 / 复制到剪贴板'],
          ['Esc', '取消'],
        ].map(([key, desc], i) => (
          <Row label={desc} last={i === 22}>
            <Label strong>{key}</Label>
          </Row>
        ))}
      </Group>
      <Group name='贴图'>
        <Row label='滚轮缩放，拖动顶部滑块或按住 ⌥ 滚动调节透明度。右键查看更多操作。' last />
      </Group>
    </View>
  );
}
function Pane() {
  return (
    <View>
      {page() === '截图' && <Capture />}
      {page() === '标注' && <Annotate />}
      {page() === '取色' && <Picker />}
      {page() === '贴图' && <Pins />}
      {page() === '录屏' && <Video />}
      {page() === '录音' && <Audio />}
      {page() === 'OCR' && <OCR />}
      {page() === '截图翻译' && <Translate />}
      {page() === '截图历史' && <History />}
      {page() === '通用' && <General />}
      {page() === '学习' && <Learn />}
    </View>
  );
}
function SidebarButton() {
  return (
    <View
      accessibilityLabel={sidebarVisible() ? '隐藏侧边栏' : '显示侧边栏'}
      role='button'
      focusable
      onPress={toggleSidebar}
      focusStyle={focus()}
      hoverStyle={{ backgroundColor: c().hover }}
      activeStyle={{ backgroundColor: c().pressed }}
      style={{ width: 34, height: 32, borderRadius: 16, justifyContent: 'center', alignItems: 'center' }}
    >
      <Glyph name='sidebar' color={c().text} size={18} />
    </View>
  );
}
// The NSWindow provides one continuous .sidebar backdrop behind the traffic lights.
// Keep its edges flush. Only selection and hover get a rounded background.
function Sidebar() {
  const compact = () => windowSize().height < 610 || fontScale() > 1.25;
  const permission = () =>
    ready() ? (permissions().screen ? '屏幕录制已授权' : '检查屏幕录制权限') : '正在连接原生模块';
  const categories: Record<number, string> = { 1: '图像', 5: '录制', 7: '识别与管理', 10: '帮助' };
  return (
    <View
      testID='settings-sidebar'
      style={{
        width: Math.max(164, Math.ceil(134 * fontScale())),
        backgroundColor: solid() ? c().side : c().sideTint,
        borderRightWidth: 0.5,
        borderColor: c().line,
      }}
    >
      <TitleBar style={{ height: 52 }} />
      <Scroll style={{ flex: 1 }} testID='navigation'>
        <View style={{ paddingHorizontal: 10, paddingBottom: 10 }}>
          {pages.map(([name, icon], i) => (
            <View>
              {categories[i] && (
                <View
                  style={{
                    marginLeft: 6,
                    marginTop: compact() ? 5 : 16,
                    height: compact() ? 16 : 20,
                    justifyContent: 'center',
                  }}
                >
                  <Text style={{ fontSize: compact() ? 10.5 : 11.5, fontWeight: 600, color: c().navGroup }}>
                    {categories[i]}
                  </Text>
                </View>
              )}
              <View
                role='button'
                accessibilityLabel={name}
                accessibilityState={{ selected: page() === name }}
                onPress={() => page.set(name)}
                focusable
                focusStyle={focus()}
                activeStyle={{ backgroundColor: c().pressed }}
                hoverStyle={{ backgroundColor: page() === name ? c().navSelection : c().hover }}
                style={{
                  flexDirection: 'row',
                  alignItems: 'center',
                  height: 32,
                  paddingHorizontal: 8,
                  gap: 7,
                  borderRadius: 8,
                  borderCurve: 'continuous',
                  backgroundColor: page() === name ? c().navSelection : 'transparent',
                  borderWidth: 0.5,
                  borderColor: display().contrast && page() === name ? c().blue : 'transparent',
                }}
              >
                <View style={{ width: 21, alignItems: 'center' }}>
                  <Glyph name={icon} size={19} color={c().navIcon} />
                </View>
                <Text style={{ fontSize: 13.5, fontWeight: page() === name ? 600 : 400, color: c().text }}>
                  {name}
                </Text>
              </View>
            </View>
          ))}
        </View>
      </Scroll>
      <View style={{ flexDirection: 'row', alignItems: 'center', marginHorizontal: 10, marginVertical: 7 }}>
        <View
          role='button'
          accessibilityLabel={permission()}
          onPress={() => page.set('通用')}
          focusable
          focusStyle={focus()}
          hoverStyle={{ backgroundColor: c().hover }}
          activeStyle={{ backgroundColor: c().pressed }}
          style={{
            flexDirection: 'row',
            gap: 6,
            flex: 1,
            alignItems: 'center',
            paddingHorizontal: 9,
            height: 34,
            borderRadius: 8,
          }}
        >
          <Glyph name='shield' size={16} color={c().muted} />
          <Label size={12} muted>
            {ready() ? (permissions().screen ? '已授权' : '检查权限') : '连接中…'}
          </Label>
        </View>
        <View
          role='button'
          accessibilityLabel='退出 MyShot'
          onPress={() => run('quit')}
          focusable
          focusStyle={focus()}
          hoverStyle={{ backgroundColor: c().hover }}
          activeStyle={{ backgroundColor: c().pressed }}
          style={{ width: 34, height: 34, borderRadius: 8, alignItems: 'center', justifyContent: 'center' }}
        >
          <Glyph name='quit' size={16} />
        </View>
      </View>
    </View>
  );
}
export function Preferences() {
  let scroll: ScrollRef | undefined;
  const chooseTab = (tab: string) => {
    scroll?.scrollTo({ y: 0, animated: false });
    subpage.set(tab);
  };
  const stacked = () => page() === '截图' && fontScale() > 1.1;
  const action = () => primary[page() === '截图' && subpage() === tabs[1] ? tabs[1] : page()];
  const stopping = () => (page() === '录屏' || page() === '录音') && !!recording();
  const exporting = () => stopping() && recording() === 'finishing';
  const title = () =>
    exporting()
      ? '正在导出…'
      : stopping()
      ? '停止录制'
      : page() === '录屏'
      ? '开始录屏'
      : action()?.[0] || '';
  return (
    <View style={{ flex: 1, flexDirection: 'row', backgroundColor: solid() ? c().bg : 'transparent' }}>
      {sidebarVisible() && <Sidebar />}
      <View style={{ flex: 1, backgroundColor: c().bg }}>
        <View style={{ flex: 1, width: '100%', alignSelf: 'center', maxWidth: 840 }}>
          <TitleBar
            style={{
              height: Math.max(52, Math.ceil(34 * fontScale()) + 18),
              backgroundColor: c().bg,
              paddingLeft: sidebarVisible() ? 10 : 99,
              paddingRight: 23,
              alignItems: 'center',
              gap: 12,
            }}
          >
            <SidebarButton />
            <View style={{ flex: 1 }}>
              <Label size={16} strong>{page()}</Label>
            </View>
            {page() === '截图' && !stacked() && <Segments select={chooseTab} />}
            <View style={{ flex: 1, alignItems: 'flex-end', minWidth: action() ? 133 : 0 }}>
              {action() && (
                <Button
                  title={title()}
                  disabled={exporting()}
                  symbol={exporting() ? undefined : stopping() ? 'stop' : action()?.[1]}
                  press={() => run(action()[1])}
                  primary
                />
              )}
            </View>
          </TitleBar>
          {stacked() && (
            <View style={{ alignItems: 'center', paddingBottom: 12 }}>
              <Segments select={chooseTab} />
            </View>
          )}
          {pages.map(([name]) =>
            page() === name && (
              <Scroll
                ref={(v) => {
                  scroll = v;
                }}
                testID='settings-scroll'
                style={{ flex: 1 }}
                fadingEdgeLength={{ start: 16, end: 22 }}
              >
                <View style={{ paddingHorizontal: 27, paddingTop: 16, paddingBottom: 16 }}>
                  <Pane />
                </View>
              </Scroll>
            )
          )}
          {status() !== '' && (
            <View
              style={{
                position: 'absolute',
                left: 25,
                right: 25,
                bottom: 21,
                alignItems: 'center',
                pointerEvents: 'box-none',
              }}
            >
              <View
                role='button'
                accessibilityLabel={status() + '，点按关闭'}
                focusable
                focusStyle={focus()}
                activeStyle={pressed()}
                onPress={() => status.set('')}
                style={{
                  ...material('notice'),
                  borderRadius: 20,
                  paddingHorizontal: 18,
                  paddingVertical: 10,
                  maxWidth: '100%',
                }}
              >
                <Label size={13} strong>{status()}</Label>
              </View>
            </View>
          )}
        </View>
      </View>
    </View>
  );
}

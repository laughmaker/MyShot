import { mount } from 'nsh';
import { isAvailable, Window } from 'nsh/desktop';
import { ready, run, start } from './ui/model';
import { Preferences } from './ui/Preferences';

function App() {
  start();
  if (!isAvailable) return <Preferences />;
  return (
    <Window
      id='main'
      title='MyShot 设置'
      kind='normal'
      level='normal'
      frame='default'
      taskbar
      activate
      focusable
      movable
      resizable
      minimizable
      maximizable
      closable
      defaultPosition='center'
      defaultSize={{ width: 900, height: 700 }}
      minSize={{ width: 840, height: 540 }}
      titleBar={{ style: 'hidden', controls: 'system', height: 52, controlsOffset: { x: 19, y: 19 } }}
      backdrop='sidebar'
      closeOnPress={false}
      onClosePress={() => Window.get('main')?.hide()}
      onFocusChange={(e) => {
        if (e.focused && ready()) run('check');
      }}
    >
      <Preferences />
    </Window>
  );
}
mount(App);

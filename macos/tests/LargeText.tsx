// A local stress case. No system preference or recording session is changed.
import { mount, setFontScale } from 'nsh';
import { Preferences } from '../ui/Preferences';
import { activeKeys, display, ready, recording } from '../ui/model';

function Review() {
  setFontScale(1.5);
  ready.set(true);
  activeKeys.set({ area: 'ctrl+alt+a', quick: '' });
  display.set({ solid: false, contrast: true, still: true, glass: true });
  recording.set('finishing');
  return <Preferences />;
}
mount(Review);

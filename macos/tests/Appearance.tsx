// Mount exactly the settings content, without shortcuts, file access or the native process.
import { mount, View } from 'nsh';
import { Preferences } from '../ui/Preferences';
import { c } from '../ui/Design';
import { display, ready } from '../ui/model';

function Review() {
  ready.set(true);
  display.set({ solid: true, contrast: false, still: true, glass: true });
  return (
    <View style={{ flex: 1, backgroundColor: c().bg }}>
      <Preferences />
    </View>
  );
}
mount(Review);

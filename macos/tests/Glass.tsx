// Empty test host. The production component sets its own navigation, controls and materials.
import { mount, View } from 'nsh';
import { Preferences } from '../ui/Preferences';
import { c } from '../ui/Design';
import { ready } from '../ui/model';

function Review() {
  ready.set(true);
  return (
    <View style={{ flex: 1, backgroundColor: c().bg }}>
      <Preferences />
    </View>
  );
}
mount(Review);

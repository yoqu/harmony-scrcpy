import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x4849; // 'HI'

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'HarmonyMirror', 'EntryAbility onCreate');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'HarmonyMirror', 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      // Keep the screen awake while mirroring.
      windowStage.getMainWindow().then((win) => {
        win.setWindowKeepScreenOn(true).catch((e: Object) => {
          hilog.warn(DOMAIN, 'HarmonyMirror', 'keepScreenOn failed: %{public}s', JSON.stringify(e));
        });
      });
    });
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'HarmonyMirror', 'EntryAbility onDestroy');
  }
}

import { UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

let primaryInUse: boolean = false;
export default class EntryAbility extends UIAbility {
  private launchUri: string = '';
  private primary: boolean = false;

  onCreate(want: Want): void {
    if (want.action === 'ohos.want.action.viewData') {
      this.launchUri = want.uri || 'invalid';
    }
    this.primary = !primaryInUse && !this.launchUri && want.parameters?.['newBoard'] !== true;
    if (this.primary) primaryInUse = true;
  }

  onDestroy(): void {
    if (this.primary) primaryInUse = false;
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    const storage = new LocalStorage();
    storage.setOrCreate('launchUri', this.launchUri);
    storage.setOrCreate('primary', this.primary);
    stage.loadContent('pages/Index', storage, (error) => {
      if (error.code) {
        hilog.error(0x0000, 'com.allenlofy.geosketch', 'Could not load canvas page (%{public}d)', error.code);
      }
    });
  }
}

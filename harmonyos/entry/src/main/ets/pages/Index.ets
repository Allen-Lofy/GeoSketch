import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { FileBridge } from '../FileBridge';

@Entry({ useSharedStorage: true })
@Component
struct Index {
  @LocalStorageProp('launchUri') launchUri: string = '';
  @LocalStorageProp('primary') primary: boolean = false;
  private context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
  private controller: webview.WebviewController = new webview.WebviewController();
  private files: FileBridge = new FileBridge(this.context,
    (id: number, json: string): void => {
      // Both arguments are encoded as literals, including strings from user documents.
      this.controller.runJavaScript('window.geoSketchReply(' + JSON.stringify(id) + ',' + JSON.stringify(json) + ')')
        .catch(() => {
          this.getUIContext().getPromptAction().showToast({ message: '文件操作完成后无法通知画板，请核对文件' });
        });
    });

  private beforeClose = async (): Promise<boolean> => {
    try {
      const block = await this.controller.runJavaScript('Boolean(window.geoSketchClosing && window.geoSketchClosing())');
      return block === 'true';
    } catch {
      // A renderer failure must not silently discard a document.
      return new Promise<boolean>((resolve) => {
        this.getUIContext().showAlertDialog({
          title: '无法检查画板',
          message: '关闭可能丢失未保存的修改。仍要关闭吗？',
          primaryButton: { value: '取消', action: () => resolve(true) },
          secondaryButton: { value: '关闭', action: () => resolve(false) },
          cancel: () => resolve(true)
        });
      });
    }
  };

  aboutToAppear(): void {
    this.files.configure(this.launchUri, this.primary);
    try {
      this.context.windowStage.getMainWindowSync().on('windowWillClose', this.beforeClose);
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '此系统无法拦截关闭，请先保存画板' });
    }
  }

  aboutToDisappear(): void {
    this.files.dispose();
    try {
      this.context.windowStage.getMainWindowSync().off('windowWillClose', this.beforeClose);
    } catch {
      // The window may already have been destroyed.
    }
  }

  build() {
    Column() {
      Web({ src: $rawfile('index.html'), controller: this.controller })
        .width('100%')
        .height('100%')
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .fileAccess(false)
        .onShowFileSelector((event) => {
          if (!event) return false;
          const options = new picker.DocumentSelectOptions();
          options.maxSelectNumber = 1;
          options.fileSuffixFilters = ['图片|.png,.jpg,.jpeg,.webp,.gif,.bmp,.heic,.avif'];
          new picker.DocumentViewPicker(this.context).select(options)
            .then((uris: string[]) => event.result.handleFileList(uris))
            .catch(() => event.result.handleFileList([]));
          return true;
        })
        .zoomAccess(false)
        .javaScriptProxy({
          object: this.files,
          name: 'GeoSketchFiles',
          methodList: [],
          asyncMethodList: ['post'],
          controller: this.controller,
          permission: '{"javascriptProxyPermission":{"urlPermissionList":[{"scheme":"resource","host":"rawfile","port":"","path":""}]}}'
        })
        .onLoadIntercept((event) => {
          const url = event.data.getRequestUrl();
          return !url.startsWith('resource://rawfile/');
        })
        .onConfirm((event) => {
          this.getUIContext().showAlertDialog({
            title: 'GeoSketch',
            message: event.message,
            primaryButton: { value: '取消', action: () => event.result.handleCancel() },
            secondaryButton: { value: '继续', action: () => event.result.handleConfirm() },
            cancel: () => event.result.handleCancel()
          });
          return true;
        })
        .onAlert((event) => {
          this.getUIContext().showAlertDialog({
            title: 'GeoSketch',
            message: event.message,
            confirm: { value: '确定', action: () => event.result.handleConfirm() },
            cancel: () => event.result.handleConfirm()
          });
          return true;
        })
        .onContextMenuShow(() => true)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F6F8FC')
  }
}

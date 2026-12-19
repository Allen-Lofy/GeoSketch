import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';

const OBJECTS: string = 'application/x-geosketch-objects';
const LIMIT: number = 16 * 1024 * 1024;

export interface BoardClip {
  objects?: string;
  png?: string;
  svg?: string;
  text?: string;
}

function checkImage(info: image.ImageInfo): void {
  if (info.size.width * info.size.height > 24000000) {
    throw new Error('图片过大，请缩小后重试');
  }
}

export async function copyBoard(clip: BoardClip): Promise<void> {
  if (!clip.objects && !clip.svg && !clip.text) throw new Error('没有可复制的内容');
  const helper = new util.Base64Helper();
  const values: Record<string, pasteboard.ValueType> = {};
  let source: image.ImageSource | undefined = undefined;
  let pixels: image.PixelMap | undefined = undefined;
  try {
    if (clip.png) {
      const bytes = await helper.decode(clip.png);
      if (bytes.length > LIMIT) throw new Error('图片过大');
      source = image.createImageSource(bytes.buffer as ArrayBuffer);
      checkImage(await source.getImageInfo());
      pixels = await source.createPixelMap();
      values[pasteboard.MIMETYPE_PIXELMAP] = pixels;
    } else if (clip.svg) {
      values[pasteboard.MIMETYPE_TEXT_PLAIN] = clip.svg;
    } else if (clip.text) {
      values[pasteboard.MIMETYPE_TEXT_PLAIN] = clip.text;
    }
    if (clip.objects) {
      const data = new util.TextEncoder().encodeInto(clip.objects);
      if (data.length > LIMIT) throw new Error('图形数据过大');
      values[OBJECTS] = data.buffer as ArrayBuffer;
    }
    const data = pasteboard.createData(values);
    const property = data.getProperty();
    property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
    data.setProperty(property);
    await pasteboard.getSystemPasteboard().setData(data);
  } finally {
    if (pixels) await pixels.release();
    if (source) await source.release();
  }
}

// Only called by a user paste action. Ignore unrelated clipboard text, links and files.
export async function pasteBoard(context: common.UIAbilityContext): Promise<BoardClip> {
  const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context,
    ['ohos.permission.READ_PASTEBOARD']);
  if (result.authResults[0] !== 0) throw new Error('未获剪贴板权限');
  const data = await pasteboard.getSystemPasteboard().getData();
  for (let i = 0; i < data.getRecordCount(); i++) {
    const record = data.getRecord(i);
    if (record.getValidTypes([OBJECTS]).length > 0) {
      const bytes = await record.getData(OBJECTS);
      if (bytes instanceof ArrayBuffer && bytes.byteLength <= LIMIT) {
        return { objects: util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(bytes)) };
      }
    }
  }
  const pixels = data.getPrimaryPixelMap();
  if (!pixels) return {};
  const packer = image.createImagePacker();
  try {
    checkImage(await pixels.getImageInfo());
    const png = await packer.packToData(pixels, { format: 'image/png', quality: 100 });
    if (png.byteLength > LIMIT) throw new Error('图片过大');
    return { png: await new util.Base64Helper().encodeToString(new Uint8Array(png)) };
  } finally {
    await packer.release();
    await pixels.release();
  }
}

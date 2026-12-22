import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BoardClip, copyBoard, pasteBoard } from './BoardClipboard';
import { AssistantHttp, checkedURL } from './AssistantHttp';
import { MovieExport } from './MovieExport';

// The demo transfers a complete document through ArkWeb, including any embedded images.
const MAX_BYTES: number = 16 * 1024 * 1024;
const CHUNK: number = 256 * 1024;

interface FileRequest {
  name: string;
  path?: string;
  text?: string;
  data?: string;
}

interface LinkRequest {
  url: string;
}

interface BoardFile {
  name: string;
  path: string;
  text?: string;
  data?: string;
}

interface FileReply {
  result?: BoardFile | BoardClip | boolean | null;
  error?: string;
}

function checkSize(bytes: number): void {
  if (bytes <= 0) {
    throw new Error('文件内容为空');
  }
  if (bytes > MAX_BYTES) {
    throw new Error('演示版支持最大 16 MiB 的文件，请减少内嵌图片或降低导出分辨率');
  }
}

function fileError(error: Error, fallback: string): Error {
  const code = (error as BusinessError).code;
  switch (code) {
    case 13900001:
    case 13900012:
    case 13900027:
      return new Error('文件访问权限不足，请重新选择文件或其他保存位置');
    case 13900002:
      return new Error('文件或目录已移动，请重新选择');
    case 13900025:
    case 13900041:
      return new Error('存储空间不足，请释放空间或换个位置保存');
    case 13900030:
      return new Error('文件名过长，请缩短后重试');
    default:
      return code ? new Error(fallback + '（错误码 ' + code + '）') : new Error(error.message || fallback);
  }
}

async function closeFile(file: fileIo.File | undefined, completed: boolean): Promise<void> {
  if (!file) {
    return;
  }
  try {
    await fileIo.close(file);
  } catch (error) {
    // Preserve an earlier read/write failure. A close failure alone must also block success.
    if (completed) {
      throw fileError(error as Error, '未能正常关闭文件，请检查文件是否完整');
    }
  }
}

async function readContents(uri: string): Promise<Uint8Array> {
  let file: fileIo.File | undefined = undefined;
  let completed = false;
  try {
    file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    const size = (await fileIo.stat(file.fd)).size;
    checkSize(size);
    const bytes = new Uint8Array(size);
    const block = new ArrayBuffer(Math.min(CHUNK, size));
    let position = 0;
    while (position < size) {
      const count = await fileIo.read(file.fd, block, { length: Math.min(block.byteLength, size - position) });
      if (count <= 0) {
        throw new Error('文件读取不完整，请重新打开');
      }
      bytes.set(new Uint8Array(block, 0, count), position);
      position += count;
    }
    completed = true;
    return bytes;
  } catch (error) {
    throw fileError(error as Error, '读取失败，请确认文件仍可访问');
  } finally {
    await closeFile(file, completed);
  }
}

async function writeContents(fd: number, bytes: Uint8Array, truncate: boolean): Promise<void> {
  try {
    let position = 0;
    while (position < bytes.byteLength) {
      const block = bytes.slice(position, position + CHUNK);
      const count = await fileIo.write(fd, block.buffer as ArrayBuffer);
      if (count <= 0) {
        throw new Error('文件未写完，请检查可用空间后重试');
      }
      position += count;
    }
    if (truncate) {
      await fileIo.truncate(fd, bytes.byteLength);
    }
    await fileIo.fsync(fd);
  } catch (error) {
    throw fileError(error as Error, '无法确认文件已写入，请另存为新文件');
  }
}

const writing = new Set<string>();
async function writeFile(uri: string, bytes: Uint8Array, expected?: Uint8Array): Promise<void> {
  if (writing.has(uri)) throw new Error('此文件正在另一个窗口中保存，请稍后重试');
  writing.add(uri);
  let file: fileIo.File | undefined = undefined;
  let completed = false;
  try {
    // The picker normally creates a new empty file. Do not truncate an existing file on open.
    file = await fileIo.open(uri, fileIo.OpenMode.WRITE_ONLY);
    const size = (await fileIo.stat(file.fd)).size;
    const original = size > 0 ? await readContents(uri) : undefined;
    if (expected && (!original || expected.length !== original.length ||
      !expected.every((value: number, index: number) => value === original[index]))) {
      throw new Error('文件已在其他窗口或应用中修改。请用 Ctrl+Shift+S 另存为，或重新打开文件');
    }
    try {
      await writeContents(file.fd, bytes, size > bytes.length);
      completed = true;
    } catch (writeError) {
      // A picker URI grants access to this file only. A sibling rename may not be authorized.
      if (original) {
        try {
          fileIo.lseek(file.fd, 0);
          await writeContents(file.fd, original, true);
        } catch (restoreError) {
          throw new Error('保存失败，原文件可能不完整。请保留画板并另存到其他位置');
        }
      }
      throw writeError as Error;
    }
  } catch (error) {
    throw fileError(error as Error, '未能保存，请另存到其他位置');
  } finally {
    try {
      await closeFile(file, completed);
    } finally {
      writing.delete(uri);
    }
  }
}

export class FileBridge {
  private context: common.UIAbilityContext;
  private reply: (id: number, json: string) => void;
  private busy: boolean = false;
  private serial: number = 0;
  private uri: string = '';
  private token: string = '';
  private snapshot?: Uint8Array;
  private launchUri: string = '';
  private primary: boolean = false;
  private network: AssistantHttp;
  private movie: MovieExport = new MovieExport();

  public configure(uri: string, primary: boolean): void {
    this.launchUri = uri;
    this.primary = primary;
  }

  private bind(uri: string, bytes: Uint8Array): string {
    this.uri = uri;
    this.token = 'board-' + (++this.serial);
    this.snapshot = bytes;
    return this.token;
  }

  constructor(context: common.UIAbilityContext, reply: (id: number, json: string) => void) {
    this.context = context;
    this.reply = reply;
    this.network = new AssistantHttp(reply);
  }

  public dispose(): void {
    this.network.close();
    this.movie.cancel();
  }

  // The only method exposed in asyncMethodList. Responses are correlated by request ID.
  public post(id: number, cmd: string, payload: string): void {
    if (!Number.isSafeInteger(id)) {
      return;
    }
    if (id < 0) {
      if (cmd === 'http') this.network.send(id, payload);
      if (cmd === 'httpCancel') this.network.cancel(id);
      return;
    }
    if (id === 0 && cmd === 'title') {
      try {
        this.context.windowStage.getMainWindowSync().setWindowTitle('GeoSketch · ' + payload.slice(0, 100))
          .catch(() => {});
      } catch {
        // The window may have closed while the final draft was being saved.
      }
      return;
    }
    if (this.busy) {
      this.reply(id, '{"error":"请先完成当前文件操作"}');
      return;
    }
    this.busy = true;
    this.dispatch(id, cmd, payload);
  }

  private async dispatch(id: number, cmd: string, payload: string): Promise<void> {
    const response: FileReply = {};
    try {
      if (cmd === 'launch') {
        if (this.launchUri) {
          const uri = this.launchUri;
          this.launchUri = '';
          if (!uri.startsWith('file://docs/') || !/\.geosketch$/i.test(new fileUri.FileUri(uri).name)) {
            throw new Error('请从文件管理中选择本地 .geosketch 画板');
          }
          response.result = await this.readBoard(uri);
        } else {
          response.result = this.primary;
        }
      } else if (cmd === 'newWindow') {
        await this.context.startAbility({
          bundleName: this.context.abilityInfo.bundleName,
          abilityName: 'EntryAbility',
          parameters: { newBoard: true }
        });
        response.result = true;
      } else if (cmd === 'close') {
        await this.context.terminateSelf();
        return;
      } else if (cmd === 'openLink') {
        const request = JSON.parse(payload) as LinkRequest;
        await this.context.openLink(checkedURL(request.url, false));
        response.result = true;
      } else if (cmd === 'movieStart') {
        response.result = await this.movie.start(this.context, payload);
      } else if (cmd === 'movieBlock') {
        await this.movie.append(payload);
        response.result = true;
      } else if (cmd === 'movieFinish') {
        await this.movie.finish();
        response.result = true;
      } else if (cmd === 'movieCancel') {
        await this.movie.cancel();
        response.result = true;
      } else if (cmd === 'copy') {
        await copyBoard(JSON.parse(payload) as BoardClip);
        response.result = true;
      } else if (cmd === 'paste') {
        response.result = await pasteBoard(this.context);
      } else if (cmd === 'open' || cmd === 'insert' || cmd === 'settings') {
        response.result = await this.pickFile(cmd);
      } else if (cmd === 'save' || cmd === 'exportFile') {
        const request = JSON.parse(payload) as FileRequest;
        response.result = await this.saveFile(request, cmd === 'save');
      } else {
        response.error = '不支持该文件操作';
      }
    } catch (error) {
      if (cmd === 'paste' || cmd === 'copy') {
        response.error = '剪贴板不可用，请检查权限或图片大小';
      } else {
        response.error = fileError(error as Error, '无法访问文件，请检查文件权限和可用空间').message;
      }
    } finally {
      this.busy = false;
    }
    this.reply(id, JSON.stringify(response));
  }

  private async pickFile(cmd: string): Promise<BoardFile | null> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = cmd === 'insert' ? ['图片或 Word 文档|.png,.jpg,.jpeg,.docx'] :
      cmd === 'settings' ? ['GeoSketch 设置|.json'] : ['几何画板|.geosketch,.json,.ggb'];
    const selected = await new picker.DocumentViewPicker(this.context).select(options);
    if (!selected || !selected[0]) {
      return null;
    }
    const uri = selected[0];
    const name = new fileUri.FileUri(uri).name;
    if (cmd === 'open') {
      if (!/\.(geosketch|json|ggb)$/i.test(name)) throw new Error('请选取画板或 GeoGebra 文件');
      return this.readBoard(uri);
    }
    if (cmd === 'settings' ? !/\.json$/i.test(name) : !/\.(png|jpe?g|docx)$/i.test(name)) {
      throw new Error('所选文件格式不支持');
    }
    // Insertions and settings never change the writable document of this window.
    return { name: name, path: '', data: await new util.Base64Helper().encodeToString(await readContents(uri)) };
  }

  private async readBoard(uri: string): Promise<BoardFile> {
    const name = new fileUri.FileUri(uri).name;
    const bytes = await readContents(uri);
    if (/\.ggb$/i.test(name)) {
      return { name: name, path: '', text: 'ggb:' + await new util.Base64Helper().encodeToString(bytes) };
    }
    // Decode after collecting all bytes so a chunk boundary can never split a UTF-8 character.
    const decoder = util.TextDecoder.create('utf-8', { fatal: true });
    const text = decoder.decodeToString(bytes).replace(/^\uFEFF/, '');
    return { name: name, path: /\.geosketch$/i.test(name) ? this.bind(uri, bytes) : '', text: text };
  }

  private async saveFile(request: FileRequest, board: boolean): Promise<BoardFile | boolean | null> {
    if (!request || typeof request.name !== 'string') {
      throw new Error('请提供文件名');
    }
    const name = request.name.replace(/[\\/:*?"<>|\x00-\x1f]/g, '-').trim();
    let bytes: Uint8Array;
    if (board) {
      if (!/\.geosketch$/i.test(name) || typeof request.text !== 'string' || !request.text.length) {
        throw new Error('缺少有效的画板内容或文件名');
      }
      bytes = new util.TextEncoder().encodeInto(request.text);
    } else {
      if (!/\.(png|svg|tex|typ|json)$/i.test(name) || typeof request.data !== 'string' || !request.data.length) {
        throw new Error('不支持该导出格式或内容为空');
      }
      bytes = await new util.Base64Helper().decode(request.data);
    }
    checkSize(bytes.byteLength);

    // Only this window's current picker/launch URI can be used for a direct save.
    if (board && request.path) {
      if (this.token !== request.path || !this.uri || !this.snapshot) {
        throw new Error('当前文件授权已失效，请用 Ctrl+Shift+S 另存为');
      }
      await writeFile(this.uri, bytes, this.snapshot);
      this.snapshot = bytes;
      return { name: new fileUri.FileUri(this.uri).name, path: this.token };
    }
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [name];
    const selected = await new picker.DocumentViewPicker(this.context).save(options);
    if (!selected || !selected[0]) {
      return null;
    }
    const uri = selected[0];
    const actualName = new fileUri.FileUri(uri).name;
    await writeFile(uri, bytes);
    if (!board) {
      return true;
    }
    return { name: actualName, path: /\.geosketch$/i.test(actualName) ? this.bind(uri, bytes) : '' };
  }
}

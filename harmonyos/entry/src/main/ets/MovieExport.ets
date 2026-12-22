import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

interface MovieRequest {
  name: string;
  size: number;
  offset: number;
  data: string;
}

const writers = new Set<string>();

// Stage the movie in private cache. No path from JavaScript is used for file access.
export class MovieExport {
  private dir: string = '';
  private target: string = '';
  private size: number = 0;
  private count: number = 0;
  private file?: fileIo.File;
  private committing: boolean = false;

  public async start(context: common.UIAbilityContext, payload: string): Promise<boolean> {
    const request = JSON.parse(payload) as MovieRequest;
    const name = request.name.replace(/[\\/:*?"<>|\x00-\x1f]/g, '-').trim();
    if (!/\.mp4$/i.test(name) || !Number.isSafeInteger(request.size) || request.size < 32) {
      throw new Error('无效的 MP4 文件');
    }
    if (this.target) throw new Error('正在保存视频');
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [name];
    const selected = await new picker.DocumentViewPicker(context).save(options);
    if (!selected || !selected[0]) return false;
    const target = selected[0];
    if (!/\.mp4$/i.test(new fileUri.FileUri(target).name)) throw new Error('请保留 .mp4 扩展名');
    if (writers.has(target)) throw new Error('另一个窗口正在保存该视频');
    this.target = target;
    writers.add(target);
    this.size = request.size;
    this.count = 0;
    try {
      this.dir = await fileIo.mkdtemp(context.cacheDir + '/movie-XXXXXX');
      this.file = await fileIo.open(this.dir + '/video', fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
      return true;
    } catch {
      await this.cancel();
      throw new Error('无法创建视频临时文件，请检查可用空间');
    }
  }

  public async append(payload: string): Promise<void> {
    const block = JSON.parse(payload) as MovieRequest;
    if (!this.file || block.offset !== this.count) throw new Error('视频数据次序错误');
    const bytes = await new util.Base64Helper().decode(block.data);
    if (!bytes.length || bytes.length > 524288 || this.count + bytes.length > this.size) {
      throw new Error('视频数据大小错误');
    }
    let pos = 0;
    while (pos < bytes.length) {
      const n = await fileIo.write(this.file.fd, (pos ? bytes.slice(pos) : bytes).buffer as ArrayBuffer);
      if (n <= 0) throw new Error('未能写入完整视频');
      pos += n;
      this.count += n;
    }
  }

  public async finish(): Promise<void> {
    if (!this.file || this.count !== this.size) throw new Error('视频数据不完整');
    this.committing = true;
    let dest: fileIo.File | undefined = undefined;
    try {
      await fileIo.close(this.file);
      this.file = undefined;
      dest = await fileIo.open(this.target, fileIo.OpenMode.WRITE_ONLY);
      const oldSize = (await fileIo.stat(dest.fd)).size;
      if (oldSize) {
        const original = await fileIo.open(this.target, fileIo.OpenMode.READ_ONLY);
        try {
          await fileIo.copyFile(original.fd, this.dir + '/previous');
        } finally {
          await fileIo.close(original);
        }
      }
      try {
        await fileIo.copyFile(this.dir + '/video', dest.fd);
        if ((await fileIo.stat(dest.fd)).size < this.size) throw new Error('视频数据不完整');
        await fileIo.truncate(dest.fd, this.size);
        await fileIo.fsync(dest.fd);
      } catch {
        if (oldSize) {
          fileIo.lseek(dest.fd, 0);
          await fileIo.copyFile(this.dir + '/previous', dest.fd);
          await fileIo.truncate(dest.fd, oldSize);
          await fileIo.fsync(dest.fd);
        }
        throw new Error('未能保存完整视频，请检查可用空间');
      }
    } finally {
      try {
        if (dest) await fileIo.close(dest);
      } finally {
        this.committing = false;
        await this.cancel();
      }
    }
  }

  public async cancel(): Promise<void> {
    if (this.committing) return;
    const file = this.file;
    const dir = this.dir;
    this.file = undefined;
    this.dir = '';
    writers.delete(this.target);
    this.target = '';
    if (file) await fileIo.close(file).catch(() => {});
    if (dir) {
      await fileIo.unlink(dir + '/video').catch(() => {});
      await fileIo.unlink(dir + '/previous').catch(() => {});
      await fileIo.rmdir(dir).catch(() => {});
    }
  }
}

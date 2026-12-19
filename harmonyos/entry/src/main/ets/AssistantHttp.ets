import { http } from '@kit.NetworkKit';
import { url, util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

interface Credentials {
  Authorization?: string;
}

interface Request {
  url: string;
  stream?: boolean;
  body?: string;
  headers?: Credentials;
}

interface Response {
  chunk?: string;
  status?: number;
  error?: string;
}

interface Pending {
  client: http.HttpRequest;
  timer: number;
  finish: () => void;
}

export function checkedURL(value: string, local: boolean): string {
  const error = new Error('接口地址要用 https（本机的服务除外）');
  if (typeof value !== 'string' || /[\s\\\x00-\x1f]/.test(value)) throw error;
  let target: url.URL;
  try {
    target = url.URL.parseURL(value);
  } catch {
    throw error;
  }
  if (!target.hostname || target.username || target.password) throw error;
  if (target.protocol === 'https:') return target.href;
  if (local && target.protocol === 'http:' &&
      /^(localhost|127\.0\.0\.1|\[::1\]|::1)$/i.test(target.hostname)) return target.href;
  throw error;
}

// One transport per window. Only assistant.js supplies these requests, never a remote page.
export class AssistantHttp {
  private reply: (id: number, json: string) => void;
  private active: Map<number, Pending> = new Map();

  constructor(reply: (id: number, json: string) => void) {
    this.reply = reply;
  }

  private emit(id: number, result: Response): void {
    this.reply(id, JSON.stringify(result));
  }

  public cancel(id: number): void {
    const p = this.active.get(id);
    if (!p) return;
    this.active.delete(id);
    clearTimeout(p.timer);
    p.finish();
    p.client.destroy();
  }

  public close(): void {
    for (const id of this.active.keys()) this.cancel(id);
  }

  public async send(id: number, payload: string): Promise<void> {
    let req: Request;
    let address: string;
    try {
      req = JSON.parse(payload) as Request;
      address = checkedURL(req.url, true);
      if (req.headers?.Authorization && /[\r\n]/.test(req.headers.Authorization)) throw new Error('密钥格式不正确');
    } catch (e) {
      this.emit(id, { error: (e as Error).message });
      return;
    }
    const client = http.createHttp();
    const limit = req.stream ? 300000 : 30000;
    const timer = setTimeout(() => {
      this.cancel(id);
      this.emit(id, { error: '服务商没有回应，稍后再试' });
    }, limit);
    const ended = new Promise<void>((resolve) => {
      this.active.set(id, { client: client, timer: timer, finish: resolve });
    });
    try {
      const headers: Record<string, string> = {};
      if (req.headers?.Authorization) headers['Authorization'] = req.headers.Authorization;
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET, header: headers, usingCache: false,
        connectTimeout: 30000, readTimeout: limit, maxRedirects: 0
      };
      if (typeof req.body === 'string') {
        headers['Content-Type'] = 'application/json; charset=utf-8';
        options.method = http.RequestMethod.POST;
        options.extraData = req.body;
      }
      const codec = new util.Base64Helper();
      client.on('dataReceive', (part: ArrayBuffer) => {
        if (!this.active.has(id)) return;
        // Keep UTF-8 and SSE framing in the page so a network boundary can split any character.
        for (let pos = 0; pos < part.byteLength; pos += 65536) {
          const data = new Uint8Array(part, pos, Math.min(65536, part.byteLength - pos));
          this.emit(id, { chunk: codec.encodeToStringSync(data) });
        }
      });
      client.on('dataEnd', () => this.active.get(id)?.finish());
      const status = await client.requestInStream(address, options);
      await ended;
      if (this.active.has(id)) this.emit(id, { status: status });
    } catch (e) {
      if (this.active.has(id)) {
        const code = (e as BusinessError).code;
        this.emit(id, { error: '连不上服务商，请检查网络和接口地址' + (code ? '（' + code + '）' : '') });
      }
    } finally {
      this.cancel(id);
    }
  }
}

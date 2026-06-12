import streamer from 'libstreamer.so';
import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x4849;
const STREAM_PORT = 8642;
const INPUT_PORT = 8643;
const TARGET_WIDTH = 720;        // downscale long-edge for bandwidth/latency
const BITRATE = 8_000_000;       // 8 Mbps
const FPS = 60;

interface CaptureSize {
  width: number;
  height: number;
}

@Entry
@Component
struct Index {
  @State status: string = 'Idle';
  @State streaming: boolean = false;
  @State resolution: string = '';
  private timer: number = -1;

  aboutToAppear(): void {
    const size = this.computeSize();
    this.resolution = `${size.width}×${size.height} @${FPS}fps`;
  }

  aboutToDisappear(): void {
    this.stopStream();
  }

  private computeSize(): CaptureSize {
    let w = 1080;
    let h = 2340;
    try {
      const d = display.getDefaultDisplaySync();
      w = d.width;
      h = d.height;
    } catch (e) {
      hilog.warn(DOMAIN, 'HarmonyMirror', 'getDefaultDisplaySync failed: %{public}s', JSON.stringify(e));
    }
    // Scale so the shorter edge (width in portrait) becomes TARGET_WIDTH, keep even dims.
    const scale = TARGET_WIDTH / w;
    let outW = Math.round(w * scale);
    let outH = Math.round(h * scale);
    outW = outW - (outW % 2);
    outH = outH - (outH % 2);
    return { width: outW, height: outH };
  }

  private startStream(): void {
    const size = this.computeSize();
    this.resolution = `${size.width}×${size.height} @${FPS}fps`;
    const rc: number = streamer.start(STREAM_PORT, size.width, size.height, BITRATE, FPS);
    if (rc === 0) {
      this.streaming = true;
      this.status = `Listening on :${STREAM_PORT} — grant the capture prompt`;
      // Start the low-latency input channel and request injection authorization
      // (shows a one-time consent dialog so the Mac can control the device).
      streamer.startInput(INPUT_PORT);
      streamer.requestInputAuth();
      this.startPolling();
    } else {
      this.status = `Failed to start (code ${rc})`;
    }
  }

  private stopStream(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    streamer.stopInput();
    streamer.stop();
    this.streaming = false;
    this.status = 'Stopped';
  }

  private startPolling(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
    }
    this.timer = setInterval(() => {
      const connected: boolean = streamer.isStreaming();
      const auth: number = streamer.inputAuthStatus();
      const authText: string = auth === 2 ? 'input✓' : (auth === 1 ? 'input…' : 'input✗');
      this.status = (connected ? 'Streaming to macOS' : `Listening on :${STREAM_PORT}…`) + `  (${authText})`;
    }, 1000);
  }

  build() {
    Column({ space: 20 }) {
      Text('HarmonyMirror')
        .fontSize(30)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')

      Text(this.resolution)
        .fontSize(14)
        .fontColor('#9AA0A6')

      Row({ space: 8 }) {
        Circle({ width: 10, height: 10 })
          .fill(this.streaming ? '#34C759' : '#8E8E93')
        Text(this.status)
          .fontSize(15)
          .fontColor('#C7C7CC')
      }

      Button(this.streaming ? 'Stop Mirroring' : 'Start Mirroring')
        .width(220)
        .height(48)
        .backgroundColor(this.streaming ? '#FF3B30' : '#0A84FF')
        .onClick(() => {
          if (this.streaming) {
            this.stopStream();
          } else {
            this.startStream();
          }
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#000000')
  }
}

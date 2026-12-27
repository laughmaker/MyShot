"""Cross-check ShotEngine's generated fixtures using FFprobe and FFmpeg. No playback."""
import argparse
import json
from pathlib import Path
import subprocess


def run(*args):
    return subprocess.check_output(args, timeout=15)


def check(ok, name):
    if not ok:
        raise ValueError(name)


def inspect(root, name, codecs, duration=1, channels=2, frames=None):
    source = root / name
    check(source.resolve(strict=True) == source and source.is_file(), name)
    raw = run('ffprobe', '-v', 'error', '-show_entries',
              'stream=codec_name,codec_type,sample_rate,channels,width,height,nb_frames:format=duration',
              '-of', 'json', source)
    asset = json.loads(raw)
    streams = asset['streams']
    length = float(asset['format']['duration'])
    check(sorted(s['codec_name'] for s in streams) == sorted(codecs), f'{name} 轨道')
    if duration is not None:
        check(abs(length - duration) < 0.055, f'{name} 时长')
    details = []
    for track in streams:
        codec = track['codec_name']
        if track['codec_type'] == 'video':
            n = int(track['nb_frames'])
            check((track['width'], track['height']) == (320, 180), f'{name} 画面尺寸')
            check(n == frames if frames is not None else n >= 3, f'{name} 帧数')
            details.append(f'{codec} 320 × 180 · {n} 帧')
        else:
            check(track['sample_rate'] == '48000' and track['channels'] == channels, f'{name} 音频')
            details.append(f'{codec} 48 kHz · {channels} 声道')
    print(f'✓ {name}  {length:.3f} 秒  ' + ' / '.join(details))
    return length


def check_frames(path):
    data = run('ffmpeg', '-v', 'error', '-i', path, '-vf', 'format=rgb24,crop=1:1:160:90',
               '-fps_mode', 'passthrough', '-f', 'rawvideo', '-')
    colors = [tuple(data[i:i+3]) for i in range(0, len(data), 3)]
    check(len(set(colors)) >= 3 and colors[-1][0] - colors[0][0] >= 40, f'{path.name} 画面未按预期变化')
    print(f'✓ {path.name} 逐帧解码，中心像素 {len(set(colors))} 种颜色，红色通道由 {colors[0][0]} 变为 {colors[-1][0]}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path, help='测试目录，由 ShotEngine --self-test 输出')
    parser.add_argument('--offscreen', action='store_true')
    args = parser.parse_args()
    root = args.root.resolve(strict=True)
    check(root.is_dir() and root.name.startswith('myshot-check-'), '请传入自测目录')
    inspect(root, 'video.mp4', ['h264'], frames=10)
    inspect(root, 'mix.mp4', ['aac', 'h264'], frames=10)
    inspect(root, 'trim.mp4', ['aac', 'h264'], duration=0.5)
    inspect(root, 'test.gif', ['gif'], frames=10)
    for name in ['mix.m4a', 'mono.m4a', 'capture.mov', 'test.wav', 'levels.wav', 'mono.wav',
                 'test.aiff', 'loud.aiff', 'silence.caf']:
        codec = {'.m4a': 'aac', '.aiff': 'pcm_s16be', '.caf': 'pcm_f32le'}.get(Path(name).suffix, 'pcm_s16le')
        inspect(root, name, [codec], channels=1 if name.startswith('mono.') else 2)
    if not args.offscreen:
        movie = inspect(root, 'window.mp4', ['h264'], duration=None)
        gif = inspect(root, 'window.gif', ['gif'], duration=None)
        check(0.5 < movie < 2 and abs(gif - movie) < 0.11, '实录和 GIF 时长不一致')
        check_frames(root / 'window.mp4')
        check_frames(root / 'window.gif')


if __name__ == '__main__':
    main()

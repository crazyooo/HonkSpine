#!/usr/bin/env python3
"""Generate HonkSpine's bundled effects and Mandarin voice lines offline."""
import argparse
import math
from pathlib import Path
import struct
import subprocess
import sys
import wave


def effect(path, notes, honk=False):
    rate = 44100
    samples = bytearray()
    for hz, duration in notes:
        for i in range(int(rate * duration)):
            t = i / rate
            envelope = min(1, t / 0.008) * min(1, (duration-t) / 0.026) * math.exp(-2.5*t/duration)
            phase = math.tau * hz * (t + (0.18*t*t/duration if honk else 0))
            value = math.sin(phase) + (0.42 if honk else 0.19)*math.sin(2*phase) + 0.13*math.sin(3*phase)
            samples.extend(struct.pack('<h', int(13000*value*envelope)))
    with wave.open(str(path), 'wb') as sound:
        sound.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
        sound.writeframes(samples)


LINES = {'crit': ['脖子收一收，屏幕不会跑。', '这位同学，你的腰下班了吗？', '抬起头来，让大鹅看看你的气势。',
                  '再往前一点，就要钻进屏幕啦。', '坐直一点，大鹅正在巡逻。'],
         'praise': ['漂亮，这个坐姿我给满分。', '稳住了，保住连击！']}


def make_voice(root, temporary):
    for kind, lines in LINES.items():
        (root / kind).mkdir(exist_ok=True)
        for line in lines:
            wav = temporary / 'tingting.wav'
            subprocess.run(['say', '-v', 'Tingting', '--file-format=WAVE', '--data-format=LEI16@22050',
                            '-o', str(wav), line], check=True)
            with wave.open(str(wav)) as sound:
                if sound.getnframes() < sound.getframerate() // 5:
                    raise ValueError('Tingting 未生成有效语音，请检查系统中文语音及语音服务访问权限。')
            target = root / kind / (line + '.m4a')
            subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', str(wav), str(target)], check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('resources', type=Path)
    parser.add_argument('temporary', type=Path)
    args = parser.parse_args()
    root = args.resources
    root.mkdir(parents=True, exist_ok=True)
    args.temporary.mkdir(parents=True, exist_ok=True)
    (root / 'sfx').mkdir(exist_ok=True)
    effect(root / 'sfx/honk.wav', [(310, 0.13), (370, 0.18)], True)
    effect(root / 'sfx/parry.wav', [(880, 0.09), (1320, 0.23)])
    effect(root / 'sfx/levelup.wav', [(660, 0.10), (825, 0.10), (990, 0.10), (1320, 0.32)])
    try:
        make_voice(root, args.temporary)
    except (OSError, ValueError, wave.Error, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        return 2
    print('资源已生成：3 个 WAV、7 条中文 M4A。')
    return 0


if __name__ == '__main__':
    sys.exit(main())

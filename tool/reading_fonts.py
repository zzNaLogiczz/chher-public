#!/usr/bin/env python3
"""Builds the bundled reading fonts from their upstream releases.

    python3 tool/reading_fonts.py --tongyong 通用规范汉字表.txt \
        --wenkai LXGWWenKaiGB-Regular.ttf --serif NotoSerifSC[wght].ttf \
        --fangsong ZhuqueFangsong-Regular.ttf --xiaolai Xiaolai-Regular.ttf \
        --youzai Yozai-Regular.ttf --marker LXGWMarkerGothic-Regular.ttf \
        --smiley SmileySans-Oblique.ttf --neoxihei LXGWNeoXiHei.ttf

Subsetted fonts keep 通用规范汉字表 (8105), GB 2312 and common symbols and are
renamed so that no Reserved Font Name stays in a Modified Version. Smiley Sans
and LXGW Neo XiHei ship as the unmodified upstream files. The picker previews
hold only the two glyphs of 读帖. Needs fontTools.
"""
import argparse
import os
import shutil

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

OUT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'fonts')
PREVIEW_TEXT = '读帖'
NAME_IDS = (1, 2, 3, 4, 6, 16, 17, 18, 21, 22, 25)


def charset(tongyong):
    text = open(tongyong, encoding='utf-8').read()
    chars = {ord(c) for c in text if 0x3400 <= ord(c) <= 0x2FFFF}
    for b1 in range(0xB0, 0xF8):
        for b2 in range(0xA1, 0xFF):
            try:
                chars.add(ord(bytes([b1, b2]).decode('gb2312')))
            except UnicodeDecodeError:
                pass
    for lo, hi in ((0x20, 0x7F), (0xA0, 0x100), (0x2000, 0x2070),
                   (0x2100, 0x2200), (0x2460, 0x2500), (0x25A0, 0x2700),
                   (0x3000, 0x3040), (0x3040, 0x3100), (0xFF00, 0xFFF0)):
        chars.update(range(lo, hi))
    return sorted(chars)


def rename(font, family, style):
    table = font['name']
    table.names = [n for n in table.names if n.nameID not in NAME_IDS]
    postscript = (family + '-' + style).replace(' ', '')
    for name_id, value in ((1, family), (2, style), (3, 'Chhers:' + postscript),
                           (4, family if style == 'Regular' else family + ' ' + style),
                           (6, postscript)):
        table.setName(value, name_id, 3, 1, 0x409)
        table.setName(value, name_id, 1, 0, 0)
    bold = style == 'Bold'
    os2 = font['OS/2']
    os2.usWeightClass = 700 if bold else 400
    os2.fsSelection = (os2.fsSelection & ~0b1100001) | (0b100000 if bold else 0b1000000)
    font['head'].macStyle = (font['head'].macStyle & ~1) | (1 if bold else 0)


def build(src, dst, family, style, unicodes, weight=None):
    font = TTFont(src)
    if weight is not None:
        font = instancer.instantiateVariableFont(font, {'wght': weight})
    options = subset.Options()
    options.layout_features = ['*']
    options.hinting = False
    options.name_IDs = ['*']
    options.name_languages = ['*']
    options.notdef_outline = True
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=unicodes)
    subsetter.subset(font)
    rename(font, family, style)
    font.save(dst)
    return os.path.getsize(dst)


def main():
    parser = argparse.ArgumentParser()
    for key in ('tongyong', 'wenkai', 'serif', 'fangsong', 'xiaolai', 'youzai',
                'marker', 'smiley', 'neoxihei'):
        parser.add_argument('--' + key, required=True)
    args = parser.parse_args()
    unicodes = charset(args.tongyong)
    preview = [ord(c) for c in PREVIEW_TEXT]
    os.makedirs(os.path.join(OUT, 'preview'), exist_ok=True)
    jobs = [
        (args.wenkai, 'ChhersKai', 'Chhers Kai', None),
        (args.fangsong, 'ChhersFangsong', 'Chhers Fangsong', None),
        (args.xiaolai, 'ChhersXiaolai', 'Chhers Xiaolai', None),
        (args.youzai, 'ChhersYouzai', 'Chhers Youzai', None),
        (args.marker, 'ChhersMarker', 'Chhers Marker', None),
    ]
    for src, stem, family, _ in jobs:
        size = build(src, os.path.join(OUT, stem + '-Regular.ttf'), family, 'Regular', unicodes)
        print(stem, size)
    for style, weight in (('Regular', 400), ('Bold', 700)):
        size = build(args.serif, os.path.join(OUT, 'ChhersSerif-%s.ttf' % style),
                     'Chhers Serif', style, unicodes, weight)
        print('ChhersSerif', style, size)
    for src, name in ((args.smiley, 'SmileySans-Oblique.ttf'),
                      (args.neoxihei, 'LXGWNeoXiHei.ttf')):
        shutil.copyfile(src, os.path.join(OUT, name))
        print(name, os.path.getsize(src))
    peeks = [(args.wenkai, 'Kai', None), (args.serif, 'Serif', 400),
             (args.fangsong, 'Fangsong', None), (args.xiaolai, 'Xiaolai', None),
             (args.youzai, 'Youzai', None), (args.marker, 'Marker', None),
             (args.smiley, 'Oblique', None)]
    for src, name, weight in peeks:
        size = build(src, os.path.join(OUT, 'preview', 'ChhersPeek-%s.ttf' % name),
                     'Chhers Peek ' + name, 'Regular', preview, weight)
        print('peek', name, size)


if __name__ == '__main__':
    main()

"""Create deterministic data outside the app's production data directory."""
import argparse
import pathlib

parser = argparse.ArgumentParser()
parser.add_argument("directory", type=pathlib.Path)
parser.add_argument("--count", type=int, default=100000)
parser.add_argument("--visual", action="store_true")
args = parser.parse_args()
root = args.directory
root.mkdir(parents=True, exist_ok=True)
if any(root.iterdir()):
    raise SystemExit("Choose an empty fixture directory")
if args.visual:
    groups = {"设计档案": ["视觉识别手册.pdf","界面组件.sketch","配色研究.png","图标草图.svg","字形对照.pdf","信息架构.fig"],
              "山海编辑部": ["海岸田野笔记.md","十二月选题.pages","出版时间表.numbers","影像清单.csv","采访提纲.docx","周末书目.txt"],
              "声音采集": ["山谷晨雾.wav","城市环境录音.aiff","录音说明.md","轨道清单.csv"],
              "摄影手记": ["林间光影.heic","暮色接触印样.jpg","工作室侧记.md","旅行索引.json"],
              "开发": ["SearchEngine.swift","IndexSnapshot.swift","月度发布记录.md","BuildSettings.json"]}
    for group, files in groups.items():
        folder=root/group
        folder.mkdir()
        for i, name in enumerate(files):
            (folder/name).write_text((group+" · "+name+"\n")*(20+i*15))
else:
    exts=["swift","md","png","pdf","txt","json","rs","log"]
    for i in range(args.count):
        folder=root/f"volume-{i%40:02d}"/f"batch-{i%213:03d}"
        folder.mkdir(parents=True,exist_ok=True)
        stem="report" if i%29==0 else "entry"
        (folder/f"{stem}-{i:07d}.{exts[i%len(exts)]}").touch()

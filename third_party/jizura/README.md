# JIZURA 字面 0.13.0

歌词样式「字面」用 JIZURA 的文字 PV 引擎把同步歌词排成镜头：版式、入场、停留、退场、装饰、转场和配色由引擎按种子组合。

- 来源 [852wa/JIZURA](https://github.com/852wa/JIZURA) @ `4c8278cef161b38b132055e7b5efa112a5d41790`
- [MIT 许可](LICENSE)，原样复制自上游
- `jizura.js` 由 `python tool/update_jizura.py` 生成：上游 `src/*.js` 按文件名拼接，去掉编辑器界面 `12_ui.js`，再应用 [`patches/`](patches/) 中的 ECHO 补丁。转场复用上一镜头尾帧和变形字形的匹配结果。MP4 封装库不随附。
- 宿主页 `assets/jizura/host.html` 只用 `J.defaultProject`、`J.omakase`、`J.plan`、`J.faceOf`、`J.FONTS`、`J.cutAt`、`J.Renderer`、`J.designSize`、`J.komaOf`、`J.stepDur`

宿主页通过 `J.fontCSS` 和 `J.varFontCSS` 统一用系统字体测量、绘制歌词，保留原有字重变化，无需下载字体。

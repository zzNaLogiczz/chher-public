# 参与开发

Chhers 直接获取源站 HTML，再解析为数据模型和 Flutter 界面。网络层支持 HTTP 与 WebView，Android 原生通道负责图片处理、输入法兼容、刷新率和安装等能力。

## 运行

需要 Flutter **3.44.2**、Dart **3.12.2**、JDK **17** 和 Android SDK，设备为 Android 9.0 及以上。

```sh
git clone https://github.com/zzNaLogiczz/chher-public.git
cd chher-public
flutter pub get
flutter run
```

连接多个设备时，先运行 `flutter devices`，再用 `flutter run -d <设备ID>` 指定目标设备。普通开发使用调试签名即可。

## 代码结构

```text
lib/
  network/       网络请求、Cookie 与会话
  parser/        HTML 解析
  data/          数据仓库与业务编排
  attachments/   图片处理与上传状态
  pages/         页面
  widgets/       业务组件
  ui/、design/   通用交互与视觉规范
  update/        更新检查、下载与验签
```

## 检查

```sh
flutter analyze
flutter test
```

解析器测试使用人工构造的 HTML，无需登录论坛。样本维护方式见 [test_data/README.md](test_data/README.md)。

## 构建正式 APK

先准备自己的 Android 签名密钥，再复制配置示例：

```sh
cp android/key.properties.example android/key.properties
```

在 `android/key.properties` 中填写 keystore 路径、别名和密码，然后构建：

```sh
tool/build_release.sh 1.0.22   # 传入版本号，生成包含全部支持架构的通用包
```

安装包位于 `build/release/<版本>/chher-<版本>.apk`，同时包含 ARM64、ARMv7 和 x86_64。新旧客户端统一获取通用包，无需按原安装包类型分组。

原生库采用压缩打包，调试符号单独保存在同目录的 `symbols/` 中，维护者应保留它们以便解析崩溃日志。版本号 `x.y.z` 对应 versionCode `x×10000 + y×100 + z`（如 `1.0.22` 对应 `10022`），不要使用会增加版本号偏移的 `--split-per-abi`。

默认构建不连接更新服务器，也不显示检查更新入口。需要自己的更新服务时，将 `config/update.example.json` 复制为 `config/update.local.json`，在 `CHH_UPDATE_ENDPOINTS` 中填写 http(s) 服务根地址，多个地址用逗号分隔。正式构建脚本自动读取本地配置。配置缺失或地址为空时关闭更新，格式无效时停止构建。`flutter run` 不自动读取此文件。自建服务还需使用自己的响应签名密钥，并对应修改 `lib/update/update_endpoints.dart` 的验签公钥。

`config/*.local.json` 已被 Git 忽略，不得作为资源文件加入 `pubspec.yaml`。公开仓库只保留空白示例；构建日志不要输出配置内容。地址启用后会编译进 APK，安装包中的地址仍可被提取，本地配置用于避免公开源码泄露，并不提供安装包内的地址保密。

自行签名的包不能覆盖维护者签名的版本。分发衍生版本时，请使用自己的应用标识、签名及更新服务，并遵守项目许可。

## 语音输入（可选）

开通腾讯云「实时语音识别」后，复制配置示例。

```sh
cp config/voice.example.json config/voice.local.json
```

腾讯云「账号信息」页分别列有「账号 ID」和 **APPID**。将 **APPID** 填入 `CHH_VOICE_APP_ID`，再将 API 密钥的 SecretId 和 SecretKey 填入 `CHH_VOICE_SECRET_ID` 和 `CHH_VOICE_SECRET_KEY`。`CHH_VOICE_ENGINE` 可留空，默认使用 `16k_zh_en_2.0`。

`tool/build_release.sh` 自动读取语音配置。各类构建都在本机密钥和语音服务地址均未配置时隐藏语音输入。已配置更新服务时，正式构建脚本会拒绝内置语音密钥，识别地址由服务器签发。

用 `flutter run` 启用本机签名时，显式传入配置文件。

```sh
flutter run --dart-define-from-file=config/voice.local.json
```

密钥会编进安装包，可被提取。只在自用构建中使用密钥，请勿分发含密钥的安装包。建议使用仅授权 `QcloudASRFullAccess` 的子用户密钥，只购买资源包，保持后付费关闭。

## 反馈与贡献

欢迎通过 [Issue](https://github.com/zzNaLogiczz/chher-public/issues) 提交问题和建议，或通过 Pull Request 改进代码。反馈问题时，请附上复现步骤、应用与 Android 版本；日志和截图请先去除个人信息。提交贡献前，请确认你有权提供相关代码和素材；贡献的版权仍属于其权利人。

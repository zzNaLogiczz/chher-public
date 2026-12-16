# 第三方软件与素材声明

本项目的许可证仅适用于有权按该许可证授权的项目代码。第三方软件、图形、字体及其修改仍受各自许可证约束；本项目的非商业限制和单独商业授权不替代第三方许可证，也不限制第三方原本授予的权利。

## Flutter 与直接运行时依赖

下表按当前 `pubspec.lock` 及 Flutter 3.44.2 SDK 中随包提供的 `LICENSE` 文件核对。依赖通过 Flutter/Dart 工具下载，完整依赖版本以 `pubspec.lock` 为准。此表列出直接运行时依赖，不是 APK 内全部传递依赖及原生库的完整清单；分发二进制时还须保留实际构建中各组件要求的许可证和声明。

| 组件 | 核对版本 | 许可证 | 主要版权归属与许可原文 |
| --- | --- | --- | --- |
| Flutter SDK | 3.44.2 | BSD-3-Clause | The Flutter Authors；[原文](https://github.com/flutter/flutter/blob/3.44.2/LICENSE) |
| cupertino_icons | 1.0.9 | MIT | Vladimir Kharlampidi；[原文](https://pub.dev/packages/cupertino_icons/versions/1.0.9/license) |
| crypto | 3.0.7 | BSD-3-Clause | the Dart project authors；[原文](https://pub.dev/packages/crypto/versions/3.0.7/license) |
| dio | 5.11.1 | MIT | Wen Du、The CFUG Team；[原文](https://pub.dev/packages/dio/versions/5.11.1/license) |
| html | 0.15.7 | MIT | HTML 解析器原作者、Mozilla Foundation、Google LLC 等，完整名单见[原文](https://pub.dev/packages/html/versions/0.15.7/license) |
| flutter_inappwebview | 6.1.5 | Apache-2.0 | 上游项目及贡献者；[原文](https://pub.dev/packages/flutter_inappwebview/versions/6.1.5/license) |
| solar_icons（Dart 包代码） | 0.2.0 | BSD-3-Clause | Sebastine Odeh；[原文](https://pub.dev/packages/solar_icons/versions/0.2.0/license)。原始图形另见下节。 |
| motor | 1.1.0 | MIT | Tim Lehmann for whynotmake.it；[原文](https://pub.dev/packages/motor/versions/1.1.0/license) |
| card_swiper | 3.0.1 | MIT | Ankur Panchani；[原文](https://pub.dev/packages/card_swiper/versions/3.0.1/license) |
| smooth_sheets | 1.2.0 | MIT | Daichi Fujita；[原文](https://pub.dev/packages/smooth_sheets/versions/1.2.0/license) |
| url_launcher | 6.3.3 | BSD-3-Clause | The Flutter Authors；[原文](https://pub.dev/packages/url_launcher/versions/6.3.3/license) |
| url_launcher_android | 6.3.25 | BSD-3-Clause | The Flutter Authors；[原文](https://pub.dev/packages/url_launcher_android/versions/6.3.25/license) |
| record | 7.2.0 | BSD-3-Clause | openapi4j authors；[原文](https://pub.dev/packages/record/versions/7.2.0/license) |

开发工具和测试依赖也保留各自许可证；不因仅用于开发而改为本项目许可证。

## Android 图片编码

| 组件 | 上游提交 | 许可证及版权声明 |
| --- | --- | --- |
| jpegli 编码器 | `c7d342c25d3587ac0110c915989ad94f414b6c8d` | JPEG XL Project Authors，BSD-3-Clause。[原文](third_party/jpegli/LICENSE) |
| Highway SIMD | `271a9a0ed9de1232d9117f1572c3fe28f8542ec1` | Google LLC，Apache-2.0 或 BSD-3-Clause。[原文](third_party/highway/LICENSE) |
| libjpeg-turbo ABI 头文件 | `8ecba3647edb6dd940463fedf38ca33a8e2a73d1` | IJG、BSD-3-Clause、zlib。[许可汇总](third_party/libjpeg-turbo/LICENSE.md)、[IJG 原文](third_party/libjpeg-turbo/README.ijg) |

源码沿用 Phase 0 验证的版本。构建只使用编码器、所需的 SIMD 源文件及 ABI 头文件。Android APK 包含上表的许可原文。

## 相机与 GIF 编码

| 组件 | 核对版本 | 许可证及版权声明 |
| --- | --- | --- |
| Flutter camera | 0.11.2+1 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/camera/versions/0.11.2+1/license) |
| camera_android_camerax | 0.6.17+1 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/camera_android_camerax/versions/0.6.17+1/license) |
| camera_avfoundation | 0.9.23+2 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/camera_avfoundation/versions/0.9.23+2/license) |
| camera_platform_interface | 2.15.1 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/camera_platform_interface/versions/2.15.1/license) |
| camera_web | 0.3.6 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/camera_web/versions/0.3.6/license) |
| cross_file | 0.3.5+5 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/cross_file/versions/0.3.5+5/license) |
| flutter_plugin_android_lifecycle | 2.0.29 | The Flutter Authors，BSD-3-Clause。[原文](https://pub.dev/packages/flutter_plugin_android_lifecycle/versions/2.0.29/license) |
| stream_transform | 2.1.2 | The Dart project authors，BSD-3-Clause。[原文](https://pub.dev/packages/stream_transform/versions/2.1.2/license) |
| AndroidX CameraX（core、camera2、lifecycle、video） | 1.4.1 | The Android Open Source Project，Apache-2.0。[原文](third_party/camera-android/LICENSE) |
| AndroidX concurrent-futures-ktx、tracing-ktx | 1.1.0、1.2.0 | The Android Open Source Project，Apache-2.0。[原文](third_party/camera-android/LICENSE) |
| Guava Android、failureaccess、listenablefuture shim | 33.4.0-android、1.0.2、9999.0-empty-to-avoid-conflict-with-guava | Google，Apache-2.0。[原文](third_party/camera-android/LICENSE) |
| AutoValue、JSR 305、Error Prone、J2ObjC 注解 | 1.6.3、3.0.2、2.36.0、3.0.0 | Apache-2.0。[原文](third_party/camera-android/LICENSE) |
| Checker Framework Qualifiers | 3.43.0 | The Checker Framework developers，MIT。[包内原文](third_party/camera-android/checker-qual-LICENSE.txt) |
| giflib 编码子集 | 6.1.3 | Gershon Elber、Eric S. Raymond、Otto Moerbeek，MIT。各源文件保留上游版权声明。[原文](third_party/giflib/LICENSE) |

Flutter 自动将 Dart 依赖的许可打入应用 `NOTICES`。Android 与 iOS 额外登记 giflib 原文及版权声明。Android 也登记表中 CameraX、Guava 及其新增传递组件的许可。

## iOS 原生组件

| 组件 | 核对版本 | 许可证及版权声明 |
| --- | --- | --- |
| OrderedSet（flutter_inappwebview_ios 的依赖） | 6.0.3 | Weebly，MIT。[原文](third_party/orderedset/LICENSE) |

iOS 安装包以 `OrderedSet.framework` 的形式包含该组件，版本以 `ios/Podfile.lock` 为准。插件的 iOS 实现（flutter_inappwebview_ios、camera_avfoundation、record_darwin、url_launcher_ios）属于 Dart 包，许可随 Flutter `NOTICES` 打入应用。OrderedSet 许可原文：

```text
Copyright (c) 2015, Weebly

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.m of source code must retain the above copyright notice, this list of conditions and the following disclaimer. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution. Neither the name of Weebly nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission. THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL Weebly, Inc BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## 阅读字体

「阅读设置」里可选的内置字体。标为「修改版」的只做了两件事：用 fontTools 裁剪字符（通用规范汉字表 8105 字、GB 2312，以及常用标点、符号、拉丁字母和假名），并改用 Chhers 开头的新名字，未使用任何保留字体名。`assets/fonts/preview/` 里的 Chhers Peek 系列是只含「读帖」两个字的进一步裁剪，用在字体选择卡片上。每款字体的版权声明和许可全文见表中链接。

| 应用内名称 | 打包文件 | 来源 | 版权 | 许可 |
|---|---|---|---|---|
| 霞鹜新晰黑 | `LXGWNeoXiHei.ttf`（原版，未修改） | [LXGW Neo XiHei](https://github.com/lxgw/LxgwNeoXiHei) 1.309 | LXGW | IPA Font License v1.0（[全文](assets/fonts/LXGWNeoXiHei-IPA.txt)） |
| 思源宋体 | `ChhersSerif-Regular.ttf`、`ChhersSerif-Bold.ttf`（修改版 Chhers Serif，取可变字体的 400 和 700 字重） | [Noto Serif SC](https://github.com/notofonts/noto-cjk) 2.003 | Adobe | OFL-1.1（[全文](assets/fonts/ChhersSerif-OFL.txt)） |
| 朱雀仿宋 | `ChhersFangsong-Regular.ttf`（修改版 Chhers Fangsong） | [Zhuque Fangsong](https://github.com/TrionesType/zhuque) 0.212 | Zhejiang JadeFoci Technology Co. LTD | OFL-1.1（[全文](assets/fonts/ChhersFangsong-OFL.txt)） |
| 文楷 | `ChhersKai-Regular.ttf`（修改版 Chhers Kai） | [霞鹜文楷 GB](https://github.com/lxgw/LxgwWenKaiGB) 1.530 | LXGW、The Klee Project Authors | OFL-1.1（[全文](assets/fonts/ChhersKai-OFL.txt)） |
| 小赖字体 | `ChhersXiaolai-Regular.ttf`（修改版 Chhers Xiaolai） | [小赖字体](https://github.com/lxgw/kose-font) 3.126 | LXGW、Nozomi Seto | OFL-1.1（[全文](assets/fonts/ChhersXiaolai-OFL.txt)） |
| 悠哉字体 | `ChhersYouzai-Regular.ttf`（修改版 Chhers Youzai） | [悠哉字体](https://github.com/lxgw/yozai-font) 0.868 | LXGW、Y.Oz（Y.OzVox） | OFL-1.1（[全文](assets/fonts/ChhersYouzai-OFL.txt)） |
| 得意黑 | `SmileySans-Oblique.ttf`（原版，未修改） | [得意黑 Smiley Sans](https://github.com/atelier-anchor/smiley-sans) 2.0.1 | atelierAnchor | OFL-1.1（[全文](assets/fonts/SmileySans-OFL.txt)） |
| 霞鹜漫黑 | `ChhersMarker-Regular.ttf`（修改版 Chhers Marker） | [霞鹜漫黑](https://github.com/lxgw/LxgwMarkerGothic) 1.015 | The LXGW Marker Gothic Project Authors | OFL-1.1（[全文](assets/fonts/ChhersMarker-OFL.txt)） |

- 霞鹜文楷的保留字体名包括「霞鹜」和「LXGW」，所以修改版在应用里只叫「文楷」。
- 得意黑和霞鹜新晰黑按原文件打包：前者的保留字体名包括「得意黑」，后者的 IPA 许可要求修改版换名并附带差异说明。原样分发两者都不受这些限制。
- 这 8 份许可原文作为资源随安装包一起分发（`assets/fonts/` 下的 txt 文件）。

## Solar Icons 图形

图形来自 **Solar Icon Set by 480 Design**，通过 `solar_icons` 的 Flutter 图标字体封装使用。原始图形按 **Creative Commons Attribution 4.0 International（CC BY 4.0）** 许可；Dart 包代码的 BSD-3-Clause 许可与图形许可是不同层次的授权。

- 原作：[Solar Icon Set / 480 Design](https://www.figma.com/community/file/1166831539721848736)，[作者仓库](https://github.com/480-Design/Solar-Icon-Set)。
- 图形许可：[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，[完整法律文本](https://creativecommons.org/licenses/by/4.0/legalcode)。
- 图形许可说明：[Solar Icons 项目说明](https://solar-icons.dev/docs/v1/community/license)。
- 使用方式：图形由上游包封装为字体；应用在界面中设置尺寸、颜色，发布构建会裁剪未使用的字形。

分发这些图形或其衍生版本时，须保留作者归属、许可链接，并按 CC BY 4.0 标明修改；本项目不对这些图形另加禁止商业使用的限制。

## Gradle Wrapper

仓库包含 Gradle Wrapper 启动脚本及 `android/gradle/wrapper/gradle-wrapper.jar`。JAR 中的 `Implementation-Version` 和 `build-receipt.properties` 标明它来自 **Gradle 2.10**，上游提交为 `276bdcded730f53aa8c11b479986aafa58e124a6`。`gradle-wrapper.properties` 配置下载的 **Gradle 8.12** 是被启动的构建工具版本，两者不能混同。

该 JAR 未内置 `LICENSE` 或 `NOTICE`，已在仓库中补充：

- [完整 Apache License 2.0](third_party/gradle/LICENSE)。
- [Wrapper 与 CLI 组件的版权和来源声明](third_party/gradle/NOTICE)。

本仓库中的 JAR 仅包含 `org.gradle.wrapper`、`org.gradle.cli` 类及构建元数据；没有将 Gradle 完整发行版的 Groovy、SLF4J、JUnit、JCIFS 等库一起提交。下载的 Gradle 发行版自带自己的完整许可证和声明，不能用本节替代。

## 站点内容与品牌

Chiphell 的商标、名称、站点图片、用户帖子及其他远程内容归各自权利人所有，不由本项目许可证或本项目商业授权授予使用权。本项目是非官方客户端，不代表 Chiphell 或上述第三方为本项目背书。

- 微信、支付宝的名称、商标与品牌色归腾讯、蚂蚁集团等各自权利人。应用只用文字和品牌色标示付款方式，不使用其标志图形，与其无隶属或合作关系。
- 「支持开发」页中的收款码归作者本人所有，仅用于本项目的支持入口，不随代码授权。

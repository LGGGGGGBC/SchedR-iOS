# SchedR iOS

天津工业大学校园助手 **SchedR 的 iOS 版（一期：课表核心）**。

Android 原项目：[Alansmaolt/SchedR](https://github.com/Alansmaolt/SchedR)（Kotlin + Jetpack Compose + Chaquopy 跑 Python 抓教务）。
本项目用 SwiftUI 重写了 iOS 端，**不依赖 Python、不依赖任何第三方库**，用原生 URLSession + CryptoKit 直接跟 URP 教务系统通信。

## 一期做了什么

- **教务登录**：复刻 Android 端 `urp_bridge.py` 的登录链路 —— 先取验证码图建立 JSESSIONID，再取登录页拿 `tokenValue`，最后 POST `/j_spring_security_check`；密码按页面 `md5.min.js` 的规则做双 MD5（`md5(md5(pw+SALT)) + "*" + md5(md5(pw))`），与 Android 端单测向量一致。
- **验证码手动输入**：iOS 端没有跑 Tesseract 的环境，一期改成显示验证码图、手动输入，点图可换一张；登录失败自动换新验证码（URP 的验证码是一次性的，提交即作废）。
- **课表抓取与解析**：请求 `ajaxStudentSchedule/callback`，按 `urp_bridge.py` 的字段规则解析 `xkxx → timeAndPlaceList`，处理周次位图、`1-16周(单)` 文本、单双周；并把教务下发的单节粒度按「课名+星期+周次+地点+教师」合并成连堂课。
- **课表网格**：7 天 × 1-10 节的周视图，周次左右切换、「本周」回跳，课程按名字取稳定配色，点格子看详情。
- **日程**：今天 / 明天课程时间线，标出「正在上课」「下一节」，下拉手动同步。
- **我的**：开学第一周周一可改（周次靠它推算）、重新登录、清空本地数据。

## 还没做（Android 版有，iOS 一期没搬）

空闲教室、成绩、考试、座位预约、U净（洗衣/饮水/洗浴/吹风）、学习通作业、快递、电费、桌面小组件、上课提醒，以及验证码自动识别。

## 怎么出 ipa

iOS 应用必须在 macOS + Xcode 上编译，所以本仓库自带 GitHub Actions 工作流（`.github/workflows/ios-ipa.yml`）：

- 推送到 `main` 或手动 `workflow_dispatch` 触发
- 跑在 `macos-15-intel`（Intel runner；本账号下 `macos-14` 会解析成不可用的 arm64 配置，`macos-13` 已下线）
- `brew install xcodegen` 生成工程，再 `xcodebuild` 以 `CODE_SIGNING_ALLOWED=NO` 编出未签名包，打包成 `Payload/SchedR.app` 的 ipa
- 产物：Actions 运行页 → Artifacts → `SchedR-unsigned-ipa`（里面是 `SchedR-unsigned.ipa`，约 280 KB）

## 自签安装

1. 从 Actions 下载 `SchedR-unsigned-ipa`（.zip）并解压出 `SchedR-unsigned.ipa`
2. 用全能签 / 爱思助手 / AltStore / Sideloadly 等工具，选自己的证书签名后安装
3. 免费个人证书签的包 7 天到期，到期重新签一次

Bundle ID：`com.lggggggbc.schedr`（用免费证书若提示已被占用，在签名工具里改成唯一值即可）。App 图标目前是空的，签名工具里可以顺手换一个。

## 本地开发

```bash
brew install xcodegen
xcodegen generate
open SchedR.xcodeproj
```

要求 Xcode 15+（工作流实测 Xcode 16.4）、iOS 16.0 以上真机/模拟器。`SchedR.xcodeproj` 与 `Info.plist` 由 `project.yml` 生成，不进仓库。

## 目录

```
project.yml                     XcodeGen 工程描述
SchedRiOS/Sources/
  Models.swift                  Course / Semester / 节次时间 / 周次计算
  Store.swift                   本地数据（Application Support JSON）+ 钥匙串存密码
  URPService.swift              URP 登录、课表接口、Cookie 持久化
  URPParser.swift               课表 JSON → Course，周次与连堂合并
  LoginView.swift               登录页（验证码手动）
  ScheduleView.swift            课表网格 + 课程详情
  AgendaView.swift              日程（今天/明天/下一节）
  SettingsView.swift            学期、账号、数据、关于
  RootView.swift                TabView 与启动登录门
  Theme.swift                   配色
.github/workflows/ios-ipa.yml   出未签名 ipa
```

## 说明

非官方项目，与天津工业大学、超星学习通、U净均无隶属关系。账号密码只存本机（密码进钥匙串），登录后直接跟 `jwxs.tiangong.edu.cn` 通信，不经过任何中转服务器。仅供个人非商业使用，禁止商用，沿用原项目的 MIT License 与使用声明。

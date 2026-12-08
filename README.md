# SchedR iOS
天津工业大学校园助手 **SchedR 的 iOS 版**（一期：课表核心；二期：成绩 / 考试 / 空闲教室 / 电费）。
Android 原项目：[Alansmaolt/SchedR](https://github.com/Alansmaolt/SchedR)（Kotlin + Jetpack Compose + Chaquopy 跑 Python 抓教务）。
本项目用 SwiftUI 重写了 iOS 端，**不依赖 Python、不依赖任何第三方库**，用原生 URLSession + CryptoKit / CommonCrypto 直接跟学校系统通信。

## 已完成

### 一期 · 课表核心
- **教务登录**：复刻 Android 端 `urp_bridge.py` 的登录链路 —— 先取验证码图建立 JSESSIONID，再取登录页拿 `tokenValue`，最后 POST `/j_spring_security_check`；密码按页面 `md5.min.js` 的规则做双 MD5（`md5(md5(pw+SALT)) + "*" + md5(md5(pw))`）。
- **验证码手动输入**：iOS 端没有跑 Tesseract 的环境，改成显示验证码图、手动输入，点图换一张；登录失败自动换新验证码。
- **课表抓取与解析**：请求 `ajaxStudentSchedule/callback`，解析 `xkxx → timeAndPlaceList`，处理周次位图与单双周，并按「课名+星期+周次+地点+教师」合并连堂课。
- **课表网格**：7 天 × 1-10 节周视图，周次左右切换、「本周」回跳，课程稳定配色，点格子看详情。
- **日程**：今天 / 明天时间线，标出「正在上课」「下一节」，下拉同步。
- **我的**：开学第一周周一可改、重新登录、清空本地数据。

### 二期 · 校园页
- **成绩查询**：URP 成绩页是空壳，页面里只有一段 `var url = "/student/integratedQuery/scoreQuery/<每会话随机串>/allPassingScores/callback"`，所以先用正则抠出这个动态地址再取 JSON（`lnList → cjList`），取不到时回退 HTML 表格解析。按学期分组，标出总学分与加权绩点。
- **考试安排**：先打固定入口 `examinationManagement/examPlan/index`，解析不到再从登录后菜单里按关键词（examPlan / examinationManagement / 考试）发现路径；自写 HTML 表格解析器（`rowspan`/`colspan` 展开 + 表头别名映射，先精确再包含匹配）。
- **空闲教室**：校区硬编码四个（东区 02 / 西区 01 / 北区 03 / 师范大学校区 04），先 POST `freeClassroom/today` 把校区写进会话，再 GET `today/<节次>?dayplus=<0|1|2>` 取 JSON；节次按两节一组，可选连续区间，楼栋折叠展开、教室内按区/楼层/教室号排序。
- **宿舍电费（慧新E校）**：复刻 `PowerApi.kt` —— 先取 `/berserker-secure/keyboard` 的键位映射表和 uuid，把密码数字逐位替换后拼 `<mapped>$1$<uuid>`，POST `/berserker-auth/oauth/token` 换 token（约 70 天），业务统一走 `/charge/feeitem/getThirdData`（���权头是 `synjones-auth`）。四级选择：校区 → 楼栋 → 楼层 → 房间 → 读数；token 失效自动用记住的密码重登。

## 还没做
座位预约、学习通作业、U净（洗衣/饮水/洗浴/吹风）、快递、桌面小组件、上课提醒，以及验证码自动识别。

## 怎么出 ipa
iOS 应用必须在 macOS + Xcode 上编译，所以本仓库自带 GitHub Actions 工作流（`.github/workflows/ios-ipa.yml`）：
- 推送到 `main` 或手动 `workflow_dispatch` 触发
- 跑在 `macos-15-intel`（Intel runner；本账号下 `macos-14` 会解析成不可用的 arm64 配置，`macos-13` 已下线）
- `brew install xcodegen` 生成工程，再 `xcodebuild` 以 `CODE_SIGNING_ALLOWED=NO` 编出未签名包，打包成 `Payload/SchedR.app` 的 ipa
- 产物：Actions 运行页 → Artifacts → `SchedR-unsigned-ipa`（里面是 `SchedR-unsigned.ipa`，约 300 KB）
- 失败时自动把编译错误摘要推到 `ci-log` 分支的 `ci-errors.txt`，方便匿名排查

## 自签安装
1. 从 Actions 下载 `SchedR-unsigned-ipa`（.zip）并解压出 `SchedR-unsigned.ipa`
2. 用全能签 / 爱思助手 / AltStore / Sideloadly 等工具，选自己的证书签名后安装
3. 免费个人证书签的包 7 天到期，到期重新签一次

Bundle ID：`com.lggggggbc.schedr`（用免费证书若提示已被占用，在签名工具里改成唯一值即可）。App 图标目前是空的，签名工具里可以顺手换一个。
电费走明文 HTTP（`http://wxykt.tiangong.edu.cn`），Info.plist 已开 ATS 例外。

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
  URPSchoolService.swift        成绩 / 考试 / 空闲教室 + HTML 表格解析
  PowerService.swift            慧新E校电费（键盘映射登录、四级节点、读表）
  LoginView.swift               登录页（验证码手动）
  ScheduleView.swift            课表网格 + 课程详情
  AgendaView.swift              日程（今天/明天/下一节）
  CampusView.swift              校园页入口
  ScoresView.swift              成绩
  ExamsView.swift               考试安排
  FreeClassroomView.swift       空闲教室
  PowerView.swift               宿舍电费
  SettingsView.swift            学期、账号、数据、关于
  RootView.swift                TabView 与启动登录门
  Theme.swift                   配色
.github/workflows/ios-ipa.yml   出未签名 ipa
```

## 说明
非官方项目，与天津工业大学、超星学习通、U净均无隶属关系。账号密码只存本机（密码进钥匙串），登录后直接跟学校系统通信，不经过任何中转服务器。仅供个人非商业使用，禁止商用，沿用原项目的 MIT License 与使用声明。

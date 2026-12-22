# 汽水音乐第三方客户端（原型）

SwiftUI iOS App 原型：听汽水音乐推荐 + 自己收藏，能听歌就行。
按苹果最新规范：SwiftUI + NavigationStack + TabView，iOS 26 Liquid Glass
（`glassEffect`，`#available(iOS 26)` 守卫，低版本回退 ultraThinMaterial），
锁屏/耳机远程控制（MPRemoteCommandCenter + NowPlaying），后台音频。

## 已实现（代码层，未真机验收）
- 扫码登录：隔离 WKWebView 加载汽水官方安全 SDK 取码，原生 CoreImage 渲染二维码，
  用汽水 App 扫码确认，会话 Cookie 交回本机。不索要账号密码。
- 推荐：播放推荐 / 熟悉模式 / 新鲜模式（`/luna/pc/feed/song-tab`），再来一批续页。
- 我的收藏：自建/收藏/系统歌单列表（`/luna/pc/me/playlist`）、歌单曲目、左滑喜欢。
- 播放：`/luna/track` 授权取 AAC 地址，AVPlayer 播放，队列上下首，迷你播放器玻璃条；打开 App 登录后自动进入推荐播放页，播放页上滑下一首、下滑上一首（像刷短视频）。
- 设备匿名注册、PC 合同参数与正文 MD5 摘要头、16 位 ID 防精度丢失。

协议事实参考 MIT 开源插件 xTreeRoot/mygo-music-soda 的公开说明，代码独立实现，
未复制其代码。GitHub 仓库未建，等确认后再公开。

## 卡点与风险（重要）
1. **会员加密音频（CENC）未实现**：登录会员账号后很多歌返回 CENC AES-CTR 加密 AAC，
   需下载后用内容密钥（spade_a 已实现解封装）解密 MP4 样本再播放。原型目前跳过这类歌，
   只播未加密 AAC。下一步就是写 CENC 解密器，这是能否真正"能听"的关键。
2. **试听片段**：无权限/版权受限时只给约 60 秒试听，原型检测到会跳过并提示。
3. **登录风控**：可能触发 2046 安全验证，原型未接官方验证组件，需在官方 App 先验证。
4. **非官方接口**：随时变更、限流或封号风险；仅供个人学习使用，勿商用分发。
5. Cookie 原型存 UserDefaults，正式版应改 Keychain。
6. 本机无 Xcode，未编译验收；需 GitHub Actions 或 Mac 编译后真机扫码实测。

## 构建
Xcode 打开 `SodaMusic.xcodeproj`，改 Bundle ID 为自己的，签名安装。
最低 iOS 17，iOS 26 自动启用 Liquid Glass。

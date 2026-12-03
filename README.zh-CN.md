# Magpie Omni Remote

iOS 17 及以上的原生 SwiftUI 控制中心，适配 iPhone 与 iPad。顶部切换 Magpie、DSH、T3 Code。Magpie 提供管理页面，DSH 与 T3 Code 提供原生工作区。T3 通过固定证书的 HTTPS 与 WSS 连接 Mobile Link 宿主，查看线程与 Diff、操作终端并接力到同一 Family 的对端。

在「节点」添加服务器，每个连接使用各自的 Web Key、可选 mTLS 证书和证书 SHA-256 指纹。单节点可直接连接。将一台桌面节点与一台云端节点配对后，可手动切换，或启用自动接力。在前台连续两次探测到当前节点离线且同组另一节点在线时，客户端切换后续请求的目标。鉴权或证书错误显示为降级。节点存储的数据由各自的服务器管理。

构建与验证命令见 DEVELOPMENT.md，上游来源与许可见 THIRD_PARTY_NOTICES.md。

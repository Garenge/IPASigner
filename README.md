# IPASigner

一个轻量级的 macOS 原生 iOS IPA 重签名工具（SwiftUI）。

专门解决使用通配符描述文件（`XC Wildcard` / `TeamID.*`）签发 IPA 时，部分第三方工具未将通配符 `application-identifier` 展开为具体 Bundle ID，导致系统 XPC 服务拒绝连接的问题。

## 功能特性

- **拖拽支持**：直接拖入 `.ipa`、`.mobileprovision`、`.p12` 文件
- **双证书模式**：支持直接选择本机钥匙串里的代码签名证书，或导入 `.p12`（使用临时钥匙串签名，不污染系统钥匙串）
- **签前体检**：自动解析描述文件的 Team ID、到期时间、通配符类型，并校验证书与描述文件是否匹配
- **规范展开通配符权限**：自动将 `TeamID.*` 展开为 `TeamID.<BundleID>`，生成 DER Entitlements
- **递归重签**：按顺序重签 `Frameworks`（`.dylib` / `.framework`）、`PlugIns`（`.appex`）与主程序，并执行 `codesign --verify --deep --strict`
- **可选修改 Bundle ID**：支持自定义主 App Bundle ID 并自动同步更新所有扩展前缀
- **一键安装**：通过 `xcrun devicectl` 直接将签好的 IPA 安装到已连接的 iOS 设备

## 运行与打包

### 方式 1：构建独立 `.app`
```zsh
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open dist/IPASigner.app
```

### 方式 2：使用 Xcode 打开
```zsh
open Package.swift
```

### 方式 3：运行单元测试
```zsh
swift test
```

## 签名打包与发布 Release

### 1. 本地签名打包（Universal Binary + DMG/ZIP）
```zsh
# 仅使用 Developer ID Application 签名打包
./scripts/package.sh --version 1.0.0

# 签名 + Apple 公证（推荐，需提前通过 xcrun notarytool store-credentials 配置 profile）
./scripts/package.sh --version 1.0.0 --notary-profile "notary-profile"
```

产物将输出至 `build-signed/`（包含 `.dmg`、`.zip` 与 `SHA256SUMS.txt`）。

### 2. 发布到 GitHub Release
```zsh
./scripts/publish-release.sh --version 1.0.0
```

## 系统要求

- macOS 13.0+
- Xcode 或 Command Line Tools（提供 `codesign`、`security`、`xcrun devicectl`）

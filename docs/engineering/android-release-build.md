# Android 发布打包规范

本文档约定“课小记”的 Android Release 打包方式、自动构建号（`versionCode`）生成规则与 Agent 执行流程。

## 1. 版本号与构建号分工

- **版本号（`versionName`）**：由用户指定，采用纯点分数字格式（如 `0.5.7`），严禁添加后缀（`UpdateService` 依赖纯点分数字解析比较版本）。
  - 用户可直接修改 `app/pubspec.yaml` 的 `version:` 字段，或在让 Agent 打包时口头指定版本号。
  - 当通过打包脚本传入 `--version X.Y.Z` 时，脚本会自动同步更新 `app/pubspec.yaml` 中的 `version:`。
- **构建号（`versionCode`）**：打包时自动生成 **9 位正整数**，规则如下：

| 位置 | 位数 | 含义 | 示例值 |
| --- | --- | --- | --- |
| 第 1～6 位 | 6 位 | 打包当天年月日（`YYMMDD`） | `261210`（2026年12月10日） |
| 第 7～8 位 | 2 位 | 当天第几次打包（`01`～`99`） | `01` |
| 第 9 位（个位） | 1 位 | CPU 架构码 | `1`=32位（`armeabi-v7a`），`2`=64位（`arm64-v8a`），`4`=模拟器（`x86_64`），`0`=通用胖包 / AAB |

示例（2026 年 12 月 10 日当天第 1 次打包）：
- `app-armeabi-v7a-release.apk` → `261210011`
- `app-arm64-v8a-release.apk` → `261210012`
- `app-x86_64-release.apk` → `261210014`
- `app-release.apk`（通用胖包）→ `261210010`
- `app-release.aab`（Google Play AAB）→ `261210010`

## 2. 为什么必须通过脚本 + Gradle 接管

1. Flutter 默认的 `--split-per-abi` 插件按 `abi * 1000 + baseVersionCode` 计算构建号；当基础构建号超过 3 位时，加法会污染日期位且架构码不在个位。
2. 项目在 `app/android/app/build.gradle.kts` 中通过 AGP 的 `androidComponents.onVariants(selector().withBuildType("release"))` 覆写每个产物的 `output.versionCode` 为 `base8 * 10 + abiDigit`，执行顺序位于 Flutter 插件之后，可精准覆盖。
3. 当天打包计数保存在本地文件 `app/android/.build-counter`（已加入 `.gitignore`），**仅在 `flutter build` 成功后递增**，避免 `flutter run` 调试、Gradle 同步或构建失败污染计数。

## 3. Agent 标准打包步骤

当用户要求打 Android 正式包时，Agent **禁止直接裸跑** `flutter build apk --release` 或 `flutter build appbundle --release`，必须执行仓库根目录下的 `./scripts/build_android.sh`：

1. **确认版本号**：
   - 若用户在请求中指定了新版本号（如“打一个 0.5.7 的包”），传 `--version 0.5.7`，脚本会自动更新 `app/pubspec.yaml`。
   - 若用户已提前改好 `app/pubspec.yaml` 或未要求更改版本号，直接省略 `--version`，脚本会沿用 `app/pubspec.yaml` 中的当前版本号。
2. **确认产物形态**：
   - 默认（或分架构 APK）：`./scripts/build_android.sh`（等同 `--split`）
   - 通用胖包 APK：`./scripts/build_android.sh --apk`（或 `--universal`）
   - Google Play AAB：`./scripts/build_android.sh --aab`（或 `--appbundle`）
3. **透传编译环境变量**（如反馈 Token）：
   ```bash
   ./scripts/build_android.sh --version 0.5.7 -- --dart-define=FEEDBACK_TOKEN=xxx
   ```
4. **交付核对**：
   - 脚本打包结束后会自动调用 `aapt2`（APK）或读取合并后的 `AndroidManifest.xml`（AAB），打印每个产物的真实 `versionName` 与 `versionCode`。
   - Agent 在向用户汇报打包结果时，应附上产物路径、真实 `versionName` 和 `versionCode`。

## 4. 常用命令速查

```bash
# 1. 仅预览本次版本号、当天序号和各架构构建号（不改文件、不涨号、不编译）
./scripts/build_android.sh --dry-run

# 2. 按 app/pubspec.yaml 当前版本号打分架构 Release APK（当天次数自动 +1）
./scripts/build_android.sh

# 3. 指定新版本号并自动更新 app/pubspec.yaml，再打分架构 Release APK
./scripts/build_android.sh --version 0.5.7

# 4. 打通用胖包 APK（第 9 位为 0）
./scripts/build_android.sh --apk --version 0.5.7

# 5. 打 Google Play AAB（第 9 位为 0）
./scripts/build_android.sh --aab --version 0.5.7

# 6. 特殊情况：手动指定当天序号（例如重打第 03 次，不会把当前计数往回退）
./scripts/build_android.sh --seq 3
```

## 5. 本地计数文件维护

- 文件路径：`app/android/.build-counter`（已忽略，不提交 Git）
- 文件内容示例：
  ```properties
  date=261211
  seq=2
  ```
- 跨天时脚本自动从 `01` 重新开始；如需手动重置当天计数，直接删除该文件或修改 `seq` 值即可。

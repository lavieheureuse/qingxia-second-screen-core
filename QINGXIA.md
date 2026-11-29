# 青匣副屏内核（qingxia-second-screen-core）

本仓库是 [sidebandstudio/EternalMonitor](https://github.com/sidebandstudio/EternalMonitor)（MIT）的分叉，
唯一用途：构建并打包 Windows 主机端，供轻匣（Electron 工具箱）的「iPad 副屏」插件使用。
工作分支为 `qingxia`，基于上游 tag `v0.3.6`。

## 相对上游的改动

- CI：新增 `.github/workflows/qx-core.yml`（windows-2022，测试 + release 构建）；
  删除依赖上游密钥的 `release.yml`、`nightly.yml`、`testflight.yml`、`beta-installer.yml`。

- 数据目录：`settings::app_data_dir()` 支持环境变量 `ETERNAL_APP_DATA_DIR`（非空时直接作为数据目录，不拼 `EternalMonitor`），避免与已安装的原版互相干扰。

- 计划任务改名 `Qingxia SecondScreen VDD Enable/Disable`（`vdd.rs` 常量与测试），防火墙规则改名 `Qingxia SecondScreen Host UDP`（`firewall_fix.rs::ALLOW_NAME`，其测试改为核对 `installer/qingxia/install-driver.ps1`）；`firewall.rs` 中的测试仍模拟上游 .iss，未改。
- 新增 `installer/qingxia/install-driver.ps1`、`uninstall-driver.ps1`（管理员运行，替代 Inno 安装器；结果写入 `-ResultFile` JSON），静态检查 `scripts/test_qingxia_scripts.py` 已加入 qx-core.yml。
- `installer/scripts/vdd-tasks-remove.ps1` 新增 `-TaskNamePrefix` 参数（默认值保持上游）。
- 安全加固：install-driver.ps1 把辅助脚本复制到受保护的 `%ProgramData%\Qingxia\SecondScreen\scripts`（继承关闭，SYSTEM/Administrators 完全控制，Users 只读执行），SYSTEM 计划任务只执行该副本；驱动归属标记也存放在该目录（`-Marker` 参数加入 `vdd-driver-remove.ps1`/`vdd-driver-repair.ps1`，默认值保持上游）；失败时仍会关闭虚拟显示并检查显示布局；卸载脚本在任务移除成功后删除该目录（用 `rd /s /q`，不跟随联接点）。
- 控制模式 `--control-stdio`：新模块 `host/src/control_stdio.rs`，`main.rs` 少量接线（标注 `// 青匣:`）。视同 `ETERNAL_HEADLESS=1`，但不分配控制台、不装 Ctrl 处理；stdout 只输出行式 JSON 协议（ready/pairing/status/error），控制台日志改走 stderr；stdin 收 set-config/disconnect/shutdown，stdin EOF 等同 shutdown；监听端口被占用时报 `PORT_IN_USE`，退出码 2；本模式不传声音；端口参数可写在 `--control-stdio` 之后。qx-core.yml 新增两个冒烟步骤。

- 打包发布：`scripts/qingxia/package-core.ps1` 组装 `qx-second-screen-core-<版本>-win-x64.zip`（qx-host.exe、FFmpeg DLL、driver/vdd-setup-x64.exe（固定哈希校验）、scripts、LICENSES、manifest.json）并生成 `SHA256SUMS.txt`；`qx-core.yml` 在 workflow_dispatch 时上传 artifact，推送 `qx-v*` tag 时再发布 Release。许可证在 `installer/qingxia/LICENSES/`。

- 关闭虚拟显示前先摘下：`vdd.rs::run_task` 运行 Disable 任务前调用 `detach_before_disable`，用 `SetDisplayConfig`（不带 `SDC_SAVE_TO_DATABASE`）把仍在桌面上的虚拟显示路径设为非活动，等其离开桌面并稳定 3 秒后再禁用设备；虚拟显示是唯一屏幕或摘下失败时按原样禁用。原因：Intel Iris Xe + NVIDIA 混合显卡笔记本（Win11 24H2）上，直接禁用仍在桌面上的 IddCx 设备会让画面和输入卡死到必须重启，先摘下再禁用则正常（2026-11-29 A/B 实测）。

（后续改动请在此追加）

## 合并上游

```
git fetch upstream --tags
git merge <tag>
```

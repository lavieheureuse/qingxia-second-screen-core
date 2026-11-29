# 青匣副屏内核（qingxia-second-screen-core）

本仓库是 [sidebandstudio/EternalMonitor](https://github.com/sidebandstudio/EternalMonitor)（MIT）的分叉，
唯一用途：构建并打包 Windows 主机端，供轻匣（Electron 工具箱）的「iPad 副屏」插件使用。
工作分支为 `qingxia`，基于上游 tag `v0.3.6`。

## 相对上游的改动

- CI：新增 `.github/workflows/qx-core.yml`（windows-2022，测试 + release 构建）；
  删除依赖上游密钥的 `release.yml`、`nightly.yml`、`testflight.yml`、`beta-installer.yml`。

- 数据目录：`settings::app_data_dir()` 支持环境变量 `ETERNAL_APP_DATA_DIR`（非空时直接作为数据目录，不拼 `EternalMonitor`），避免与已安装的原版互相干扰。

（后续改动请在此追加）

## 合并上游

```
git fetch upstream --tags
git merge <tag>
```

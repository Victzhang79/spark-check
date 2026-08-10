# sparkDash 本地定制补丁

本目录收录我们对 [MiaAI-Lab/sparkDash](https://github.com/MiaAI-Lab/sparkDash)（DGX Spark 多节点监控面板）的本地定制，以 `git apply` 补丁形式维护，配合 `update_sparkdash.sh` 在上游更新后自动重放。

## 补丁清单

| 补丁 | 内容 | 涉及文件 |
|---|---|---|
| `0001-systemcollector-df-fuse.patch` | `df -l` 磁盘采集加 `-x fuse` 排除和 `\|\| true` 容错（fuse 挂载在 DGX Spark 上会导致 df 报错） | `server/collectors/SystemCollector.js` |
| `0002-sparkdash-gui-toggle.patch` | 节点页头部加 **headless/desktop GUI 开关按钮**：后端 `/api/sparks/:id/gui` GET/POST 路由（SSH 到节点执行 `spark-gui`）+ 前端按钮/图标/API 客户端 | `server/index.js`、`src/api/client.ts`、`src/components/SparkPage/SparkHeader.tsx`、`src/components/ui/icons.tsx` |
| `0003-sparkdash-bluetooth-toggle.patch` | 节点页头部加**蓝牙开关按钮**：后端 `/api/sparks/:id/bluetooth` GET/POST 路由（SSH 到节点执行 `spark-bluetooth`）+ 前端按钮/BluetoothIcon/API 客户端。有线直连的推理节点可一键关蓝牙释放内存，随时可逆 | 同 0002 四个文件 |

前置依赖：目标 Spark 节点上已安装本仓库的 `spark-gui`（`/usr/local/bin/spark-gui`）和 `spark-bluetooth`（`/usr/local/bin/spark-bluetooth`），且 sparkDash 容器配置了到该节点的 SSH key 免密登录、节点 sudo 为 NOPASSWD。

## 应用方式

```bash
cd sparkDash/repo
git apply ../0001-systemcollector-df-fuse.patch
git apply ../0002-sparkdash-gui-toggle.patch   # 或 git apply --3way 容忍行号漂移
git apply ../0003-sparkdash-bluetooth-toggle.patch
# 重新构建镜像并重建容器（前端 dist 和 server 都打进镜像）
docker build -t sparkdash:latest .
```

## 上游更新后的自动重放

`update_sparkdash.sh` 是 Unraid 宿主机上的一键更新脚本（备份 → 保存全部本地 diff → fetch/fast-forward → `git apply --3way` 重放 → 重建镜像和容器 → 验证）。注意它依赖本地 ssh 别名 `mediaserver` 指向你的 Unraid 主机，以及特定的容器运行参数（br0 网络/固定 IP/挂载），**在其他环境使用前请按实际部署调整**。

重放优先级：`git apply --3way`（容忍上游行号漂移）→ 直接 `git apply` → 失败则停止等人工处理，不会静默丢弃定制。

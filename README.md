# spark-check ⚡

NVIDIA DGX Spark 无头（headless）推理节点工具集：桌面环境开关、开机自检、DGX Dashboard 局域网访问，以及 [sparkDash](https://github.com/MiaAI-Lab/sparkDash) 监控面板的配套定制补丁。

> 把 DGX Spark 当纯推理服务器用：默认进命令行、释放桌面占用、重启后一切自动恢复、随时可切回桌面。

## 组件

| 组件 | 位置 | 作用 |
|---|---|---|
| `spark-gui` | `bin/` | GNOME 桌面开关：`status` / `off`（headless）/ `on`（desktop）。只切 systemd 默认目标，不卸载任何软件，随时可逆 |
| `spark-bluetooth` | `bin/` | 蓝牙开关：`status` / `off` / `on`。有线直连的无头推理节点可关掉蓝牙释放内存，只动 bluetooth.service，随时可逆 |
| `spark-boot-check` | `bin/` | 开机自检 12 项：固定 IP / 无头模式 / 模型推理服务 / SSH / Dashboard / 定制工具，✓/✗ 输出带修复提示 |
| `dgx-dashboard-lan.service` | `systemd/` | socat 转发，把只绑 127.0.0.1 的 DGX Dashboard 暴露到局域网 |
| `sparkdash/` | — | sparkDash 监控面板的本地定制补丁（GUI 开关按钮等）+ 上游更新自动重放脚本 |

## 快速安装（在 DGX Spark 上）

```bash
curl -fsSL https://raw.githubusercontent.com/Victzhang79/spark-check/main/install.sh | sudo bash
# 或克隆后: sudo ./install.sh [--ip <LAN-IP>] [--no-relay]
```

安装后：

```bash
spark-gui status          # 查看当前桌面/无头状态
sudo spark-gui off        # 关桌面进无头（立即生效 + 重启保持）
sudo spark-gui on         # 恢复桌面
spark-boot-check          # 自检；刚开机用 spark-boot-check --wait（等模型加载）
```

DGX Dashboard 局域网直连：`http://<spark-ip>:11000/`

## 为什么需要这些

1. **无头模式释放资源**：DGX Spark 是统一内存架构，GNOME 桌面占用的每一份内存都在和模型权重/KV cache 抢预算。`spark-gui` 通过 `systemctl set-default multi-user.target` + `isolate` 切换，桌面软件完整保留，一条命令可逆。
2. **Dashboard 只绑回环**：NVIDIA 的 `dashboard-service` 二进制硬绑 `127.0.0.1:11000`（官方只支持 SSH 隧道访问）。socat 转发单元把它暴露到 LAN——注意必须绑**具体 LAN IP**，绑 `0.0.0.0` 会与回环监听冲突（EADDRINUSE）。
3. **重启/OTA 后快速验收**：`spark-boot-check` 把"IP 有没有飘、桌面有没有复活、模型有没有自己拉起、SSH 通不通"变成一条命令。已验证 DGX OS OTA 更新后全部定制存活（OTA 保留 `/etc` 和 `/home`）。
4. **监控面板里直接开关**：`sparkdash/` 下的补丁给 sparkDash 节点页加上 GUI 开关按钮，并提供上游更新后的补丁自动重放机制（`git apply --3way`），维护成本最小化。

## 自检清单（spark-boot-check 的 12 项）

1. enP7s7 固定 IP 正确
2. 默认目标 = `multi-user.target`
3. `display-manager` inactive
4. 桌面进程数 = 0（gdm3/gnome-shell/Xorg/Xwayland）
5. 推理服务 active（本例为 `ds4-serve.service`）
6. 模型端口监听 `0.0.0.0`（局域网可达）
7. 模型 API `/v1/models` 有响应（`--wait` 可等待加载）
8. `ssh.socket` active（Ubuntu 24.04 socket 激活，`ssh.service` disabled 是正常的）
9. SSH 端口 22 监听
10. Dashboard 回环监听正常
11. Dashboard LAN 转发正常
12. `spark-gui` 在位

> 第 3/5/7 项按我们的部署（DeepSeek GGUF 推理服务）设定；用别的推理栈的话改脚本里的服务名/端口即可。

## 环境假设

- DGX Spark（GB10，Ubuntu 24.04 aarch64，NetworkManager 管理网络）
- sudo NOPASSWD 或以 root 运行
- 模型推理服务为 systemd 管理（脚本默认检查 `ds4-serve.service`，可自行替换）

## License

MIT

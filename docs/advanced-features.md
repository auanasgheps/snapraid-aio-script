[← Back to README](../README.md) · [Installation](installation.md) · [Usage & Options](usage-and-options.md) · [Notifications](notifications.md) · **Advanced Features** · [Troubleshooting](troubleshooting.md)

# Advanced Features

This page covers Docker container management, custom pre/post-execution hooks, and automatic disk spindown with `hd-idle`.

---

## Docker Container Management

Managing containers before SnapRAID operations prevents active services from writing to data disks during `diff` and `sync`. Containers are automatically restored after SnapRAID finishes.

| Option | Default | Description |
| :--- | :--- | :--- |
| `MANAGE_SERVICES` | `0` | Master switch: set to `1` to enable Docker container management. |
| `DOCKER_MODE` | `1` | `1` to **pause/unpause** containers; `2` to **stop/restart** containers. |

### Local Docker Containers

| Option | Default | Description |
| :--- | :--- | :--- |
| `DOCKER_LOCAL` | `0` | Set to `1` to manage containers on the local host. |
| `SERVICES` | `"container1 container2 container3"` | Space-separated list of container names (or dynamic subshells). |

Ensure listed containers are running before the script executes, otherwise an error will be logged.

**Example:**
```bash
SERVICES="syncthing kopia nextcloud $(docker container ls -q --filter name=immich*)"
```

### Remote Docker Containers

You can manage containers across one or more remote Docker hosts over SSH.

> [!IMPORTANT]
> Passwordless SSH authentication must be configured between the SnapRAID host and each remote Docker host.

| Option | Default | Description |
| :--- | :--- | :--- |
| `DOCKER_REMOTE` | `0` | Set to `1` to enable remote Docker container management. |
| `DOCKER_USER` | `"sshusernamegoeshere"` | SSH username for remote Docker hosts. |
| `DOCKER_HOST_SERVICES` | `('HOSTIP1:c1 c2' 'HOSTIP2:c1 c2')` | Array of `'HOST:container1 container2 ...'` entries. |
| `DOCKER_DELAY` | `0` | Delay in seconds between remote Docker commands (increase if you encounter errors). |

**Example:**
```bash
DOCKER_HOST_SERVICES=('192.168.0.125:code-server portainer plex' '192.168.0.126:nextcloud handbrake transmission')
```

---

## Custom Hooks

Custom hooks let you run shell commands or scripts immediately before and after SnapRAID operations.

| Option | Default | Description |
| :--- | :--- | :--- |
| `CUSTOM_HOOK` | `0` | Set to `1` to enable custom hooks. |
| `BEFORE_HOOK_NAME` | `""` | Friendly label shown in the email report for the before-hook. |
| `BEFORE_HOOK_CMD` | `""` | Shell command/script executed after preprocessing and before SnapRAID operations. |
| `AFTER_HOOK_NAME` | `""` | Friendly label shown in the email report for the after-hook. |
| `AFTER_HOOK_CMD` | `""` | Shell command/script executed after SnapRAID operations complete. |
| `EXECUTE_BEFORE_SPINDOWN` | `0` | Set to `1` to run `AFTER_HOOK_CMD` **before** disk spindown instead of after (default). |

---

## Automatic Disk Spindown (`hd-idle`)

To spin down disks after SnapRAID operations finish, install `smartmontools` and the updated version of `hd-idle` maintained by [adelolmo](https://github.com/adelolmo/hd-idle).

> [!CAUTION]
> **Do not use the default Debian/Ubuntu `hd-idle` package.** It is outdated and incompatible with this script. If you see an error such as `hd-idle cannot spindown scsi disk /dev//dev/sda:`, you are running the old repository version and must replace it using the steps below.

### Installing `adelolmo/hd-idle` (Debian / Ubuntu)

1. Remove any existing `hd-idle` installation:
   ```bash
   sudo apt remove hd-idle
   ```
2. Add the developer's repository (see [adelolmo.github.io](https://adelolmo.github.io/) for details):
   ```bash
   sudo apt-get install apt-transport-https
   wget -O - http://adelolmo.github.io/andoni.delolmo@gmail.com.gpg.key | sudo apt-key add -
   echo "deb http://adelolmo.github.io/$(lsb_release -cs) $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/adelolmo.github.io.list
   ```
3. Update `apt` and install `hd-idle`:
   ```bash
   sudo apt update
   sudo apt install hd-idle
   ```
4. Enable spindown in `script-config.conf`:
   ```bash
   SPINDOWN=1
   ```
5. *(Optional)* If you also want `hd-idle` to manage disk spindown as a system service outside of this script, see the [OpenMediaVault hd-idle forum guide](https://forum.openmediavault.org/index.php?thread/37438-how-to-spin-down-hard-drives-with-hd-idle/).

---

| ← Previous | Home | Next → |
| :--- | :---: | ---: |
| [Notifications](notifications.md) | [README](../README.md) | [Troubleshooting](troubleshooting.md) |

この repository は、`nerves_system_rpi4` をもとに、Raspberry Pi 4 で DSI 表示装置や映像まわりを扱いやすくするために調整した Nerves システムです。

DSI 表示装置の利用、Scenic による画面描画、RTSP カメラ映像の表示、MP4 再生、DRM/KMS の検証に必要な変更を加えています。

主な変更点は、次の文書にまとめています。

- [Raspberry Pi 4 向け DSI 表示対応 Nerves システムのカスタマイズ概要](docs/nerves-system-customization-details.md)

対応するOTPバージョンについては[公式ドキュメント](https://nerves.hexdocs.pm/systems.html#compatibility) を参照。

## システムの利用・配布

[![CI](https://github.com/piyopiyoex/nerves_system_rpi4_dsi_media/actions/workflows/ci.yml/badge.svg?branch=v2.2)](https://github.com/piyopiyoex/nerves_system_rpi4_dsi_media/actions/workflows/ci.yml)

この fork は Mix パッケージ名 `nerves_system_rpi4` を維持し、GitHub Releases をビルド済みシステム（portable artifact）の配布先として利用します。Hex には公開しません。対応する artifact がない場合はソースから構築します。

開発する場合は Nerves 開発環境と just を準備し、`just info`、`just setup`、`just check` を実行します。システムの構築と portable artifact の作成は `just build`、`just lint`、`just artifact` で行います。公開に必要な対応ソースの確認資料は `just legal-info` で生成します。

配布時はマージ済みの保守ブランチ（例: `v2.2`）で CI が成功した後に `just release-notes`、`just release-check`、`just release-github` を使用します。タグ push 後の CI が draft GitHub Release を準備します。

- [システムの構築とリリース](docs/system-release.md)
- [上流 Nerves システムの更新・リリース手順](docs/upstream-maintenance.md)
- [Git 運用ガイド](docs/git-workflow.md)
- [GitHub Releases](https://github.com/piyopiyoex/nerves_system_rpi4_dsi_media/releases)

以下は、もとの `nerves_system_rpi4` の README です。

# Raspberry Pi 4 Model B (64-bit)

[![Hex version](https://img.shields.io/hexpm/v/nerves_system_rpi4.svg "Hex version")](https://hex.pm/packages/nerves_system_rpi4)
[![CI](https://github.com/nerves-project/nerves_system_rpi4/actions/workflows/ci.yml/badge.svg)](https://github.com/nerves-project/nerves_system_rpi4/actions/workflows/ci.yml)
[![REUSE status](https://api.reuse.software/badge/github.com/nerves-project/nerves_system_rpi4)](https://api.reuse.software/info/github.com/nerves-project/nerves_system_rpi4)

This is the base Nerves System configuration for the Raspberry Pi 4 Model B.

*This is the `main` branch. If you are customizing a `v1.x` system, please see
the `maint-v1.x` branch. See the "Upgrading to 2.0" section if you are upgrading
your Nerves system dependency.*

**IMPORTANT:** If your Raspberry Pi 4 was manufactured a long time ago, please
upgrade the bootloader EEPROM firmware. This has fixed issues preventing devices
from booting or rebooting. Raspberry Pi OS has a [reliable way of updating the
EEPROM](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#bootloader_update_stable).
You may have success with
[nerves_rpi_eeprom](https://github.com/fhunleth/nerves_rpi_eeprom) if you're
running a pre-2.0 firmware and haven't upgraded yet.

![Raspberry Pi 4 image](assets/images/raspberry-pi-4-model-b.jpg)
<br><sup>[Michael Henzler / Wikimedia Commons / CC BY-SA
4.0](https://en.wikipedia.org/wiki/File:Raspberry_Pi_4_Model_B_-_Top.jpg)</sup>

| Feature              | Description                      |
| -------------------- | -------------------------------- |
| CPU                  | 1.5 GHz quad-core Cortex-A72 (64-bit mode) |
| Memory               | 1 GB, 2 GB, 4 GB DRAM            |
| Storage              | MicroSD                          |
| Linux kernel         | 6.18 w/ Raspberry Pi patches     |
| IEx terminal         | HDMI and USB keyboard (can be changed to UART) |
| GPIO, I2C, SPI       | Yes - [Elixir Circuits](https://github.com/elixir-circuits) |
| ADC                  | No                               |
| PWM                  | Yes, but no Elixir support       |
| UART                 | 1 available - `ttyS0`            |
| Display              | HDMI or 7" RPi Touchscreen       |
| Camera               | Official RPi Cameras (libcamera) |
| Ethernet             | Yes                              |
| WiFi                 | Yes - VintageNet                 |
| Bluetooth            | Untested                         |
| Audio                | HDMI/Stereo out                  |

## Using

The most common way of using this Nerves System is create a project with `mix
nerves.new` and to export `MIX_TARGET=rpi4`. See the [Getting started
guide](https://nerves.hexdocs.pm/getting-started.html#creating-a-new-nerves-app)
for more information.

If you need custom modifications to this system for your device, clone this
repository and update as described in [Making custom
systems](https://nerves.hexdocs.pm/customizing-systems.html).

## Upgrading to 2.0

If your application depended on a pre-2.0 version of this Nerves system and you
are upgrading, you'll need to start validating firmware after it boots the first
time. If you don't do this, the Nerves MOTD will show that the firmware hasn't
been validated when you log in. You can manually validate by calling
`Nerves.Runtime.validate_firmware/0` or running the `fw_validate` helper at the IEx prompt.
If you don't do this, the device will run the old firmware on the next reboot.

A simple default way of validating the firmware can be enabled using
Nerves.Runtime's startup guard feature as described in [Assisted firmware
validation and automatic
revert](https://nerves-runtime.hexdocs.pm/readme.html#assisted-firmware-validation-and-automatic-revert).
Please follow the directions there for the needed config file update.

If in doubt, use `mix nerves.new` to create a new project and compare what it
creates to your project. If you haven't modified the Nerves-specific
configuration parts of your project much, the firmware validation piece should
be the main update.

Please also review your use of `Nerves.Runtime.KV` in your application since the
`nerves_fw_active` key no longer is used. Use `Nerves.Runtime.firmware_slots/0`
to determine the active firmware slot. The `nerves_fw_active` key wasn't always
accurate, so it was removed to avoid a misleading answer. The function call is
reliable and also a generic way to determine slot status on all Nerves
platforms.

## Supported WiFi devices

The base image includes drivers for the onboard Raspberry Pi 4 wifi module
(`brcmfmac` driver).

## Camera

This system supports the official Raspberry Pi camera modules via
[`libcamera`](https://libcamera.org/). The `libcamera` applications are included so it's
possible to replicate many of the examples in the official [Raspberry Pi Camera
Documentation](https://www.raspberrypi.com/documentation/computers/camera_software.html).

Here's an example commandline to run:

```elixir
cmd("libcamera-jpeg -n -v -o /data/test.jpeg")
```

On success, you'll get an image in `/data` that you can copy off with `sftp`.

Since `libcamera` is being used instead of MMAL, the Elixir
[picam](https://hex.pm/packages/picam) library won't work.

## Audio

The Raspberry Pi has many options for audio output. This system supports the
HDMI and stereo audio jack output. The Linux ALSA drivers are used for audio
output.

The general Raspberry Pi audio documentation mostly applies to Nerves. For
example, to force audio out the HDMI port, run:

```elixir
cmd("amixer cset numid=3 2")
```

Change the last argument to `amixer` to `1` to output to the stereo output jack.

## Provisioning devices

This system supports storing provisioning information in a small key-value store
outside of any filesystem. Provisioning is an optional step and reasonable
defaults are provided if this is missing.

Provisioning information can be queried using the Nerves.Runtime KV store's
[`Nerves.Runtime.KV.get/1`](https://nerves-runtime.hexdocs.pm/Nerves.Runtime.KV.html#get/1)
function.

Keys used by this system are:

Key                    | Example Value     | Description
:--------------------- | :---------------- | :----------
`nerves_serial_number` | `"12345678"`      | By default, this string is used to create unique hostnames and Erlang node names. If unset, it defaults to part of the Raspberry Pi's device ID.

The normal procedure would be to set these keys once in manufacturing or before
deployment and then leave them alone.

For example, to provision a serial number on a running device, run the following
and reboot:

```elixir
iex> cmd("fw_setenv nerves_serial_number 12345678")
```

This system supports setting the serial number offline. To do this, set the
`NERVES_SERIAL_NUMBER` environment variable when burning the firmware. If you're
programming MicroSD cards using `fwup`, the commandline is:

```sh
sudo NERVES_SERIAL_NUMBER=12345678 fwup path_to_firmware.fw
```

Serial numbers are stored on the MicroSD card so if the MicroSD card is
replaced, the serial number will need to be reprogrammed. The numbers are stored
in a U-boot environment block. This is a special region that is separate from
the application partition so reformatting the application partition will not
lose the serial number or any other data stored in this block.

Additional key value pairs can be provisioned by overriding the default
provisioning.conf file location by setting the environment variable
`NERVES_PROVISIONING=/path/to/provisioning.conf`. The default provisioning.conf
will set the `nerves_serial_number`, if you override the location to this file,
you will be responsible for setting this yourself.

## Linux kernel and RPi firmware/userland

There's a subtle coupling between the `nerves_system_br` version and the Linux
kernel version used here. `nerves_system_br` provides the versions of
`rpi-userland` and `rpi-firmware` that get installed. I prefer to match them to
the Linux kernel to avoid any issues. Unfortunately, none of these are tagged by
the Raspberry Pi Foundation so I either attempt to match what's in Raspbian or
take versions of the repositories that have similar commit times.

## Linux kernel configuration

The Linux kernel compiled for Nerves is a stripped down version of the default
Raspberry Pi Linux kernel. This is done to remove unnecessary features, select
some Nerves-specific features like F2FS and SquashFS support, and to save space.

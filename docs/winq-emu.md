# winq-emu: Windows 上で niri を動かす VM

Windows 上の WINQ-EMU（WHPX と GPU 転送に対応した QEMU のビルド）で、
このリポジトリの NixOS（niri + DMS）を VM として動かす。ホスト名は `winq-emu`。

WINQ-EMU 本家（[cmspam/winq-emu](https://github.com/cmspam/winq-emu)）は更新が止まっているので、
[Try Omarchy for Windows](https://github.com/omacom/try-omarchy-windows) が単体で配っている
WINQ-EMU ランタイム（本家 Alpha10 のソースにパッチを足して再ビルドしたもの）を使う。

- CPU は WHPX（Windows Hypervisor Platform）で `-cpu host` のまま動く
- 描画は virtio-gpu 経由で Windows の GPU に転送する（OpenGL は virgl、Vulkan は Venus）。単体 GPU が無くても CPU 内蔵 GPU で動く
- Hyper-V の VM と違って画面が CPU 描画にならないので、niri のアニメーションも実用的な速さで動く

## 構成

| ファイル | 役割 |
|---|---|
| `flake.nix` の `winq-emu` | ホスト定義。WSL 上でビルドしても `onWSL = false` に固定し、`/etc/nixos` の無い環境でも出力する |
| `hardware-configuration/winq-emu/` | QEMU ゲスト用のハードウェア設定（virtio、ラベル `nixos` のルート、起動時に自動拡張） |
| `nixos-configurations/winq-emu.nix` | VM 固有の設定、qcow2 イメージの出力（`system.build.winqImage`）、ランチャーとつなぐゲスト側のサービス |
| `modules/nixos/system/xremap.nix` | `winq-emu` のときだけ F13（`KEY_F13`）を Super に戻す |
| `scripts/winq/launcher/` | Windows 側のランチャー `niri-vm.exe`（Go）。`flake.nix` の `packages.<system>.winq-launcher` でクロスビルドする |
| `scripts/winq/guest/` | ゲスト側のクリップボード連携と再起動の通知（`winq-emu.nix` が systemd サービスにする） |
| `scripts/winq/rwin-to-f13.reg` | 右 Win を F13 に変換するレジストリ（Scancode Map） |

`scripts/winq/launcher/` と `scripts/winq/guest/` は
[Try Omarchy for Windows](https://github.com/omacom/try-omarchy-windows)（MIT License）のランチャー（`app/`）と
ゲスト側のスクリプト（`scripts/guest/`）を使う。上流は flake の入力 `try-omarchy-windows` で、URL にコミットを
固定している。上流のコードはリポジトリに置かない。ランチャーは上流のファイルをビルド時にそのまま使い、
上流の大きなファイルからは `excerpts.txt` に名前を書いた宣言だけをビルド時に `tools/excerptgen` で抜き出す。
改変は `patches/` のパッチで当てる。上流の関数を大きく削って書き直したもの（`supervise_windows.go`・
`hook_windows.go`）だけは、パッチに向かないので自前で持つ。ゲスト側の `reboot-notify` と LICENSE も
ビルド時に上流から取り込む。

### 上流への追従

1. `flake.nix` の `try-omarchy-windows` の URL のコミットを上げ、`nix flake lock` する
2. `nix build .#winq-launcher` する。パッチが当たらない、または `excerpts.txt` の宣言が上流に無いとビルドが止まるので直す。
   `supervise_windows.go`・`hook_windows.go` は上流の `app/main.go`・`app/winkey.go` の差分を見て手で追う
3. 上流の `CHANGELOG.md` でランタイムの版が上がっていれば、1 章の zip と SHA256 を合わせて差し替える
4. Windows でクリップボード、×、VM の中からの再起動を試してから push する

## 必要なもの

- Windows 10/11（x64）。仮想化支援が有効で、ハイパーバイザが動いていること
  （メモリ整合性 / VBS が有効なら追加設定は不要。そうでなければ「Windows ハイパーバイザー プラットフォーム」を有効化して再起動）
- GPU ドライバは新しいものに更新しておく（Venus は Windows 側の Vulkan ドライバを使う）
- Nix のある x86_64 の Linux（イメージとランチャーのビルド用）。WSL2 の Ubuntu でも別の Linux 機でもよい。
  イメージのビルドには KVM が要る（ランチャーのビルドには要らない）

## 1. WINQ-EMU を入れる

Try Omarchy for Windows のリリース `runtime-v1-r27` にある `winq-emu-alpha10-portable.zip` を
`%LOCALAPPDATA%\WINQ-EMU` に展開する（インストーラは無く、展開するだけ）。以下はこの場所に置いた前提で書いている。
ユーザー領域に置くので管理者権限（UAC）は要らない。
使う版は Try Omarchy 本体が `guest-build/runtime.lock.json` で固定している版に合わせる。

```powershell
$url  = 'https://github.com/omacom/try-omarchy-windows/releases/download/runtime-v1-r27/winq-emu-alpha10-portable.zip'
$sha  = '835d3b16697aa60b257f233d2de95ced47ee866ddd6aeef97b302fa336e46d57'
$zip  = "$env:TEMP\winq-emu-portable.zip"
Invoke-WebRequest $url -OutFile $zip
if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $sha) { throw 'SHA256 が一致しない' }
Expand-Archive $zip "$env:LOCALAPPDATA\WINQ-EMU" -Force   # bin\qemu-system-x86_64w.exe ができる
```

### OpenGL を Direct3D 12 経由にする（Intel の GPU）

QEMU の描画（virgl）は Windows の OpenGL を使う。Intel の OpenGL ドライバ（`igxelpicd64`）の上では、
ゲストの描画が終わらずに Windows が GPU をリセットし、その後 QEMU が落ちることがあった。
Mesa の `opengl32.dll`（d3d12 ドライバ）を QEMU の隣に置くと、OpenGL は Direct3D 12 の上で動き、
Intel の OpenGL ドライバを通らない。ゲストからは `virgl (D3D12 (...))` に見える。
d3d12 ドライバはシェーダーの検証に Microsoft の `dxil.dll` を使う（無いと初期化に失敗する）。

```powershell
$bin  = "$env:LOCALAPPDATA\WINQ-EMU\bin"
$work = "$env:TEMP\winq-mesa"; New-Item -ItemType Directory -Force $work | Out-Null
$repo = 'https://repo.msys2.org/mingw/ucrt64'
$pkgs = @{   # パッケージ = SHA256、取り出す DLL
  'mingw-w64-ucrt-x86_64-mesa-26.3.1-1-any.pkg.tar.zst'               = '8085a7a6acd2e5109c7fbbb8e00781f79a30a4a723197a3fe97d60f8f15be307', 'opengl32.dll', 'libgallium_wgl.dll'
  'mingw-w64-ucrt-x86_64-llvm-libs-23.1.5-1-any.pkg.tar.zst'          = '1739a965f2c3f8f306dfed2575fc30693d3bd0d17fe6e8d6ad99f71b3636e309', 'libLLVM-23.dll'
  'mingw-w64-ucrt-x86_64-spirv-tools-3~1.4.363.0-1-any.pkg.tar.zst'   = 'd31d67fe918aeee21d1e930fd96360856a60146d23094e4ae8baf071a4049aaa', 'libSPIRV-Tools.dll'
  'mingw-w64-ucrt-x86_64-libsystre-1.0.2-3-any.pkg.tar.zst'           = '62f564b1395d4862db1599b77f6588c32de5c80936845751cf369b31eee1560b', 'libsystre-0.dll'
  'mingw-w64-ucrt-x86_64-libtre-0.9.0-2-any.pkg.tar.zst'              = 'd50f22545c50d7c0cd584474bba83f0c7a2cd8aab1aed1ad6c1f9c6452f3c4fc', 'libtre-5.dll'
  'mingw-w64-ucrt-x86_64-libxml2-2.15.4-3-any.pkg.tar.zst'            = 'e774c85139c004ce9b4085474d6b3450526c718d2e8c555a87e47adc11f376b1', 'libxml2-16.dll'
  'mingw-w64-ucrt-x86_64-libstdc%2B%2B-16.2.0-7-any.pkg.tar.zst'      = '4dd4b216b0e92ffa160127dd50620372609e98cb219ff1c5dcb9b3fbfe153253', 'libstdc++-6.dll'
}
foreach ($p in $pkgs.Keys) {
  $f = Join-Path $work ($p -replace '%2B', '+'); Invoke-WebRequest "$repo/$p" -OutFile $f
  if ((Get-FileHash $f -Algorithm SHA256).Hash -ne $pkgs[$p][0]) { throw "SHA256 が一致しない: $p" }
  $d = "$f.d"; New-Item -ItemType Directory -Force $d | Out-Null; tar -xf $f -C $d
  $pkgs[$p][1..9] | ForEach-Object { Copy-Item "$d\ucrt64\bin\$_" $bin }
}
$dxc = Join-Path $work 'dxc.zip'
Invoke-WebRequest 'https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.9.2609/dxc_2026_09_29.zip' -OutFile $dxc
if ((Get-FileHash $dxc -Algorithm SHA256).Hash -ne 'ad31b1fc8443175d204f77a611fdb3ef2ec42759bdc2f1167368de24a4a7e7f1') { throw 'SHA256 が一致しない: dxc' }
Expand-Archive $dxc "$work\dxc" -Force; Copy-Item "$work\dxc\bin\x64\dxil.dll" $bin
[Environment]::SetEnvironmentVariable('GALLIUM_DRIVER', 'd3d12', 'User')   # Mesa に d3d12 を使わせる（無いと CPU 描画の llvmpipe になることがある）
```

ランチャー（と VM）を起動し直すと効く。戻すときは、上の DLL と `dxil.dll` を `bin` から消し、環境変数 `GALLIUM_DRIVER` を消す。
デバッガを付けて QEMU を見張る場合、DXGI がデバッガのあるときだけ出す例外 `0x87A` は処理済み（`sxe -c "gh" 0x87a`）にする。


## 2. イメージとランチャーをビルドする

Nix のある x86_64 の Linux で行う。以下の例は WSL2 の Ubuntu を想定した注記を含むが、WSL は必須ではない。

### Nix

`trusted-users` はこの flake のキャッシュ（`nixConfig`）を使うのに、`kvm` 機能はイメージ作成（内部で VM を使う）に要る。
Nix が既に入っている Linux（NixOS を含む）では、この 2 つが設定されていればよい。

```bash
curl -fsSL https://install.determinate.systems/nix | sh -s -- install --no-confirm \
  --extra-conf "trusted-users = root $(whoami)" \
  --extra-conf "extra-system-features = kvm"
```

Nix のビルド用ユーザーが `/dev/kvm` を開けるようにする（再起動しても残るよう udev ルールで書く）。

```bash
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666"' | sudo tee /etc/udev/rules.d/99-kvm-nixbld.rules
sudo udevadm trigger --name-match=kvm
```

WSL を使う場合は、既定のメモリ上限（物理メモリの半分）だとイメージ作成中にページキャッシュで上限に張り付き、
WSL 全体が応答しなくなることがある。`%USERPROFILE%\.wslconfig` で上限を上げてから `wsl --shutdown` する。

```ini
[wsl2]
memory=48GB
```

### イメージ

```bash
git clone https://github.com/ymat19/dotfiles ~/repos/dotfiles
cd ~/repos/dotfiles
# 初回ログイン用のパスワードを聞かれる（ハッシュだけがイメージに入り、リポジトリには残らない）
WINQ_INITIAL_PASSWORD_HASH=$(nix run nixpkgs#mkpasswd) \
  nix build --impure --accept-flake-config -L --out-link ~/winq-image \
  .#nixosConfigurations.winq-emu.config.system.build.winqImage
```

`~/winq-image/nixos.qcow2` ができる（20GB 強）。初回はキャッシュの取得と一部のソースビルドで数十分かかる。
イメージは中身ぎりぎりの大きさなので、Windows に置いてから広げる（3 章）。

### ランチャー（niri-vm.exe）

```bash
cd ~/repos/dotfiles
nix build --accept-flake-config --out-link ~/niri-vm .#winq-launcher
```

`~/niri-vm/bin/niri-vm.exe` ができる。Go の Windows 向けクロスビルドなので KVM は要らず、
winq-emu の VM の中でもビルドできる。

## 3. Windows に置く

ビルドした Linux から Windows へファイルを持ってくる。例:

- WSL でビルドした場合: エクスプローラーや PowerShell から `\\wsl.localhost\<ディストリビューション名>\home\<user>\...` を開く
- winq-emu の VM の中でビルドした場合: Windows から `scp -P 2223 ymat19@127.0.0.1:<パス> <置き場所>`
  （`<パス>` は `readlink -f` で Nix のストアの実パスにしたもの）

置き場所（以下はこの場所に置いた前提で書いている）:

| ファイル | 置き場所 |
|---|---|
| `nixos.qcow2` | `%LOCALAPPDATA%\niri-vm\disk.qcow2` |
| `niri-vm.exe` | `%LOCALAPPDATA%\niri-vm\niri-vm.exe` |

ディスクは書き込み可能にして広げる（Nix のストアからのコピーは読み取り専用になっている）。

```powershell
New-Item -ItemType Directory -Force "$env:LOCALAPPDATA\niri-vm"
# ここで disk.qcow2 と niri-vm.exe を上の場所にコピーしておく
Set-ItemProperty "$env:LOCALAPPDATA\niri-vm\disk.qcow2" IsReadOnly $false
Set-ItemProperty "$env:LOCALAPPDATA\niri-vm\niri-vm.exe" IsReadOnly $false
& "$env:LOCALAPPDATA\WINQ-EMU\bin\qemu-img.exe" resize "$env:LOCALAPPDATA\niri-vm\disk.qcow2" 200G
```

パーティションと ext4 は、VM の起動時に `boot.growPartition` と `autoResize` が広げる。

ランチャーを更新するときは、VM を止めてから `niri-vm.exe` を置き換える（動いている間は置き換えられない）。

## 4. 起動する

`%LOCALAPPDATA%\niri-vm\niri-vm.exe` を実行する（ダブルクリックでよい）。デスクトップ用のショートカットは、
リンク先を `"%LOCALAPPDATA%\niri-vm\niri-vm.exe"`（引数を付けるならその後ろ）にして作る。
GUI のプログラムなのでコンソールの窓は出ない。

主な引数（既定値）:

| 引数 | 既定 | 内容 |
|---|---|---|
| `-width` / `-height` | 3440 / 1440 | niri の既定モード |
| `-memory` / `-cpus` | 32G / 20 | VM のメモリと vCPU |
| `-gpu-hostmem` | 4G | virtio-gpu の blob 用ホストメモリ |
| `-share <フォルダ>` | なし | 9p で共有する（ゲストは `/mnt/windows` に自動マウントする設定） |
| `-audio` | auto | `auto` / `sdl` / `dsound` / `none`。auto は有効な再生デバイスが無ければ `none`。デバイスをつないだらランチャーを起動し直す |
| `-dns-search <a,b>` | Windows の検索リスト | VM に DHCP で渡す DNS の検索リスト。`-dns-search=` で渡さない（下の「ネットワーク」参照） |
| `-fullscreen` | なし | 全画面で起動 |
| `-ssh-port` | 2223 | ゲストの ssh を転送する `127.0.0.1` のポート |
| `-qmp-port` | 0（開かない） | QMP を `127.0.0.1` の TCP でも開く（下の「QMP」参照） |
| `-disk` / `-winq-dir` | `%LOCALAPPDATA%\niri-vm\disk.qcow2` / `%LOCALAPPDATA%\WINQ-EMU` | ディスクイメージと WINQ-EMU の場所 |

例: `niri-vm.exe -fullscreen`、`niri-vm.exe -width 1920 -height 1080`

ssh は `127.0.0.1:2223` にだけ開く。ランチャーのログ（`launcher.log`）、シリアル出力（`serial.log`）、
QEMU のエラー（`qemu-stderr.log`）は `%LOCALAPPDATA%\niri-vm\logs\` に残る。

### ランチャーがすること

Try Omarchy for Windows のランチャーと同じ方式で、次のことをする。

- **クリップボード連携**: テキスト、PNG 画像、ファイル/フォルダを Windows と VM の間で双方向にコピーできる。
  VM 側はユーザーサービス `clipboard-bridge` が QEMU の user ネットワーク越しに `10.0.2.2` のランチャーにつなぐ。
  Windows に貼り付けたファイルは `%LOCALAPPDATA%\niri-vm\Clipboard\` に置かれる
- **閉じるときの確認**: QEMU のウィンドウの × や Alt+F4 では即座に止めず、確認してから ACPI の電源ボタン
  （QMP の `system_powerdown`）で VM の中の OS を正しくシャットダウンさせる
- **VM の再起動**: QEMU を `-no-reboot` で動かし、VM の中で再起動すると QEMU がいったん終わるので、ランチャーが起動し直す。
  電源オフならランチャーも終わる。どちらかは QMP の `SHUTDOWN` イベントで決め、届かなかったときは
  VM のシャットダウン時にサービス `winq-reboot-notify` が送る通知で補う
- **スリープの無効化**: S3/S4 を無効にして、VM がサスペンドしてウィンドウが固まらないようにする
- **空きメモリの返却**: ランタイムが対応していれば（`provenance\sources.lock.json` にパッチ
  `0015-reclaim-free-guest-pages-on-whpx` がある）、virtio-balloon の free page reporting で VM が空けたメモリを Windows に返す

### QMP

ランチャーは QMP を `%TEMP%\NiriVMIPC\` の unix ソケット（Windows の AF_UNIX）で開く。外から使うときは `tools.sock` につなぐ。
既定で TCP に開かないのは、VM の中から `10.0.2.2` 経由でホストの `127.0.0.1` に届くため（Try Omarchy と同じ）。
Try Omarchy と同じく、起動直後の数秒は QMP に接続しないこと（WHPX の QEMU が止まることがある）。

## 5. 初回ログイン後

- ユーザー `ymat19`、パスワードはイメージのビルド時に入力したもの
- ssh は鍵でだけ入れる。Windows の公開鍵を VM の `~/.ssh/authorized_keys` に入れておく
- GPU 転送の確認: `eglinfo -B -p surfaceless` で `virgl (...)`、`vulkaninfo --summary` で `Virtio-GPU Venus (...)` が出ればよい
- 以後の更新は VM の中で行う（イメージの作り直しは不要）

```bash
git clone https://github.com/ymat19/dotfiles ~/repos/dotfiles
cd ~/repos/dotfiles
sudo nixos-rebuild switch --flake .#winq-emu --impure
```

## 6. Windows 側の設定

### 右 Win キーを niri の Super にする

Win キーは Windows が先に取り、特に Win+L は PowerToys などのキーフックでも止められずロックされる。
そこで右 Win をドライバの段階で F13 に変換し、VM 内の xremap が Super に戻す。

`scripts/winq/rwin-to-f13.reg` を取り込んで再起動する（管理者権限が必要）。
Scancode Map は値ごと置き換わるので、このファイルには CapsLock → 左 Ctrl も入れてある。
他の変換を使っている場合は、それも含めて書き直すこと。

確認: Windows 上で右 Win を押しても何も起きず、右 Win+L でロックされない。VM 内で右 Win+Q が効く。

### 右 Win+Tab で仮想デスクトップを切り替える

Windows の仮想デスクトップを 2 枚にし、左を Windows の作業用、右を VM（全画面）にする。
ランチャーが動いている間、右 Win+Tab で 2 枚を行き来する（VM が前面なら左へ、そうでなければ右へ）。
Tab は VM にも Windows にも渡らない。niri の Mod+Tab（直近のウィンドウ切り替え）は winq-emu では割り当てていない。

### VM から Hyper-V を操作する

VM の中のエージェントが、ホストの Windows の Hyper-V を PowerShell で操作できるようにする（任意）。
winq-emu には Skill `windows-hyperv` と ssh の別名 `windows-host`（`hyperv-ssh@10.0.2.2`、鍵 `~/.ssh/windows_ed25519`）が入る。
`10.0.2.2` は QEMU の user ネットワークから見たホストで、Windows の `127.0.0.1` に届く。

Windows 側では、Windows 標準の OpenSSH サーバーを `127.0.0.1` だけで待ち受けさせ、鍵でだけ入れるローカルユーザー `hyperv-ssh` を作る。

- **ローカルユーザーにする理由**: ドメインのアカウントは、ドメインコントローラーに届かない間、
  鍵が通ってもログオンを作れず入れない。
- **Administrators にも入れる理由**: 管理者でないユーザーは鍵ログイン（ネットワークログオン）で WMI の `Win32_*` を読めず、
  `New-VM` などが失敗する。Win32-OpenSSH では仕様とされている（PowerShell/Win32-OpenSSH #2077）。
  Hyper-V Administrators などのグループや WMI の権限を足しても解決しない。
- **入口は `hyperv-ssh` だけ**: 管理者権限を持つので、`AllowUsers` で ssh で入れるユーザーをこれだけに絞る。

MSI 版の OpenSSH（PowerShell/Win32-OpenSSH）は入れない。Windows 標準のものと同じ `sshd` のサービス名を取り合い、
Windows Update の後でサービスが消えることがある。

管理者の PowerShell で:

```powershell
Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
# 導入済みなのに sshd サービスが無いときは、公式 install-sshd.ps1 と同じ定義で登録する
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
  New-Service -Name sshd -DisplayName 'OpenSSH SSH Server' -BinaryPathName '"C:\Windows\System32\OpenSSH\sshd.exe"' -StartupType Manual
  sc.exe privs sshd SeAssignPrimaryTokenPrivilege/SeTcbPrivilege/SeBackupPrivilege/SeRestorePrivilege/SeImpersonatePrivilege
}

# ユーザー（パスワードは ssh では使わないが、ローカルのパスワード規則を満たす必要がある）
New-LocalUser -Name hyperv-ssh -Password (Read-Host -AsSecureString) -PasswordNeverExpires -AccountNeverExpires
Add-LocalGroupMember -Group (Get-LocalGroup -SID S-1-5-32-544) -Member hyperv-ssh   # Administrators
Add-LocalGroupMember -Group (Get-LocalGroup -SID S-1-5-32-578) -Member hyperv-ssh   # Hyper-V Administrators

# 鍵（Administrators の鍵はこのファイル。Administrators と SYSTEM だけが読めるようにする）
$ak = "$env:ProgramData\ssh\administrators_authorized_keys"
Set-Content $ak '<VM の ~/.ssh/windows_ed25519.pub の中身>' -Encoding ascii
icacls $ak /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F'

# ssh したときのシェルを Windows PowerShell にする
New-Item HKLM:\SOFTWARE\OpenSSH -Force | Out-Null
New-ItemProperty HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -Value "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Force | Out-Null
```

`C:\ProgramData\ssh\sshd_config` の有効な行を次のようにする（`AllowUsers` は `Match` より前）。

```
ListenAddress 127.0.0.1
PubkeyAuthentication yes
AuthorizedKeysFile	.ssh/authorized_keys
PasswordAuthentication no
KbdInteractiveAuthentication no
Subsystem	sftp	sftp-server.exe
AllowUsers hyperv-ssh
Match Group administrators
       AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
```

```powershell
& 'C:\Windows\System32\OpenSSH\sshd.exe' -t   # 設定の検査
Set-Service sshd -StartupType Automatic; Restart-Service sshd
ssh-keyscan -t ed25519 127.0.0.1               # VM の known_hosts に入れるホスト鍵
```

VM 側で:

```bash
ssh-keygen -t ed25519 -N "" -C winq-emu-vm-to-windows -f ~/.ssh/windows_ed25519   # 公開鍵を上の $ak に入れる
# 上の ssh-keyscan の出力の「127.0.0.1」を「10.0.2.2」に替えて ~/.ssh/known_hosts に足す
ssh windows-host 'Get-VM'
```

確認: Windows で `Get-NetTCPConnection -LocalPort 22 -State Listen` が `127.0.0.1` だけ。VM から `ssh windows-host 'Get-VM'` が通る。

## 既知の問題

- **画面が固まることがある**: 使用中に画面が更新されなくなったことがある。VM の中で、画面の更新が GPU の処理の
  完了待ち（`drm_atomic_helper_wait_for_fences`）から戻らなくなっていた。契機と原因は調査中
- **画面のちらつき**: 発生することがある。未調査
- **Try Omarchy for Windows と同時には起動できない**: ランチャーは Try Omarchy と同じ `127.0.0.1` のポート
  （4448・4449 がクリップボード、4450 が再起動の通知、4452 がファイル転送）を使う。ゲスト側のスクリプトがこの番号を決め打ちしているため
- **ネットワーク**: QEMU の user モード（NAT）。VM の通信は Windows の経路表に従うので、Windows が VPN につながっていれば VM も VPN を通る。
  Windows の NRPT（ドメインごとの DNS 振り分け）は効かない。
  DNS の検索リストは、ランチャーが Windows の値（`(Get-DnsClientGlobalSetting).SuffixSearchList`）を読んで
  DHCP（オプション 119）で VM に渡すので、DNS に登録された社内ホストは短い名前でも引ける
  （値はランチャーの起動時に固定。VM の中での再起動では読み直さない）。
  NetBIOS や LLMNR でしか見つからない名前は VM からは引けない

光影相册 iOS 版（零 Mac 云端免费出 .ipa 教程）
================================================

第 1 步：上传源码到 GitHub（免费）
1. 打开 https://github.com 注册或登录账号。
2. 点击右上角 "+" -> "New repository"，仓库名填 GuangyingAlbum-iOS，点 "Create repository"。
3. 在新仓库页面点 "uploading an existing file"，把本压缩包解压后的所有文件（注意包含隐藏文件夹 .github、project.yml、Sources）全部拖进去上传，点 "Commit changes"。

第 2 步：GitHub 云端自动编译出 .ipa
1. 上传后点击仓库顶部的 "Actions" 标签页。
2. 如果看到 Build iOS IPA 正在运行（黄色圆圈），等大约 3-5 分钟变成绿色对勾。
3. 点进去，在最下面 "Artifacts" 里点击下载 "GuangyingAlbum-IPA"，解压即可得到 GuangyingAlbum_unsigned.ipa！

第 3 步：在 Windows 上装进 iPhone
1. 在 Windows 电脑安装 Sideloadly（https://sideloadly.io）或 爱思助手。
2. 用数据线把 iPhone 连上电脑，在手机上点“信任此电脑”。
3. 打开 Sideloadly，把 GuangyingAlbum_unsigned.ipa 拖进去，输入你的免费 Apple ID，点 Start 自动签名并安装到 iPhone。
4. 装好后在 iPhone 打开：设置 -> 通用 -> VPN与设备管理 -> 信任你的 Apple ID，即可直接打开「光影相册」和 Pixel 1 互传！

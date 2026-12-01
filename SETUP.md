# 四人学习空间
直接打开 index.html 或用 localhost 启动预览，可体验本机模式。记录和文件存入当前浏览器的 IndexedDB。该模式没有成员身份，不能用于正式收作业。切换共享模式后，本机预览数据仍留在原浏览器。

## 连接共享后台
1. 在小组管理的 Supabase 项目中依次运行 setup.sql、discussions.sql、deletion.sql 和 migrations/001_assignment_workflow.sql（全新数据库，各执行一次）。开启 Data API，暴露 public schema。
2. 在 GitHub 建立 OAuth App，将 Supabase GitHub provider 面板给出的回调地址填入 GitHub。将 OAuth Client ID 与 Secret 配到 Supabase 的 GitHub provider，启用该登录方式。
3. 在 Supabase 的 Authentication URL Configuration 中，将正式 Pages 地址（包含仓库路径和尾斜杠）设为 Site URL 和允许的 Redirect URL。
4. 通过 GitHub 用户 API 或账号资料核实四位成员的数字 ID。在 SQL Editor 添加名单。一行一个成员，将负责发布作业的成员设为 true。使用成员愿意在公开资料旁显示的署名。
   
   ```sql
   insert into study_private.roster(github_id,display_name,is_admin)
   values ('实际数字ID','公开署名',true);
   ```
5. 在 index.html 填写 serviceURL 和 publishableKey，分别为 Supabase 项目 URL 和公开发布密钥。OAuth secret 和 service_role 密钥只放在后台。提交后将 GitHub Pages 发布源设为 main 分支根目录。
6. 用访客、负责人及另一名成员实际验证资料下载、勾选进度、作业发布、截止前的提交隔离和截止后的互评。首次上线前用短时测试作业核对服务端时间。停留在学习空间时每 15 秒同步一次，切回窗口时也会刷新。

每人有独立清单，只能勾选或重置自己的任务。小组成员可查看彼此的完成数量。资料公开，作业由小组共享。作业时间按北京时间输入，后台根据接收提交记录的时间判定迟交。上传不会覆盖之前的版本，评论绑定具体版本。资料和提交的单文件上限是 50 MB。正式收作业前应确认后台存储额度。

## 升级现有小组

1. 现有数据库只执行 [001_assignment_workflow.sql](migrations/001_assignment_workflow.sql)，再发布网页。迁移会保留已发布作业、历史版本、评论和原有进度 ID。旧作业初始互评时间沿用其截止时间。
2. 管理员登录后，在 **作业 → 管理发布权限** 中勾选需要发布作业的成员。发布者可以管理自己创建的作业。管理员可以管理全部作业，以及在截止前查看全部提交。管理员身份仍由 Supabase 成员名册控制。
3. 用一名发布者和一名普通成员验证发布、提交、截止前的可见范围及截止后的互评。已有版本的迟交状态以提交时的截止时间为准。互评已开放后，调整截止时间会保留已开放状态。归档暂停提交新版本，恢复后可继续提交。
4. 同一浏览器会保存个人的作业反馈已读记录。以后调整基础清单时，保留现有条目的数字 ID，新条目分配未使用的 ID。

运行 `node --test tests/assignments.test.js` 可检查截止分组、互评、成员去重和既有进度 ID。

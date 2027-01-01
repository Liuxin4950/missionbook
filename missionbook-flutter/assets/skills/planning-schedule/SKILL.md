---
name: planning-schedule
description: 稍后提醒、每日或每周跟进、定时报送与管理会话定时任务
---

# 会话定时跟进

“十分钟后提醒我”“工作日晚八点检查进度”用 `planningSchedule`。要把具体事项排到日历用 `mission`。两者都需要时分别核对结果。

- 先看本轮是否已提供时间和内容。缺关键时间再问，不能自行猜一个时间或把一次变成循环。
- 新建传 `method="post"`、`title`、`prompt`、`kind` 和对应时间。将 prompt 写成到时可独立执行的短指令，写明核对对象、动作和交付内容。不要把创建请求原样放进 prompt。
- “10 分钟后提醒我休息”用 `{"method":"post","title":"休息","prompt":"提醒我起身休息一下","kind":"after","intervalMinutes":10}`。每隔一段时间用 `every` 和正整数 `intervalMinutes`。
- 指定日期时用 `at` 和带时区的未来 `runAt`，如 `2030-05-20T19:30:00+08:00`。按宿主提供的设备时间换算相对日期。
- 每日用 `daily`、`hour` 和 `minute`（整点可省略分钟）。每周用 `weekly` 并提供 `weekdays`，周一为 1，周日为 7。
- “工作日晚八点检查进度”用 `{"method":"post","title":"晚间复盘","prompt":"查询今天的日程和执行记录，指出还未完成的重点并建议下一步","kind":"weekly","hour":20,"minute":0,"weekdays":[1,2,3,4,5]}`。
- 查看、调整或排除重复时用 `method="get"` 查编号。根据 `currentSession`、标题和时间区分同名任务，目标不唯一时只问要改哪一条。已有提醒改期沿用原编号，避免再建一条。
- 启停用 `update` 加 `taskId`、`enabled`，修改时间用 `update` 加 `taskId` 和完整的新周期参数。例如“改为每天 8 点半”传 `{"method":"update","taskId":"查询得到的编号","kind":"daily","hour":8,"minute":30}`。明确要求删除时用 `delete` 加 `taskId`。
- 等实际回执，说明下次时间和投递位置。应用运行时向会话投递，错过多次合并一次，忙碌或其他会话可排队。不能承诺关机闹钟或系统通知。
- 收到到期指令后，根据当时事实完成检查或直接提醒。不要再次安排同一提醒，投递成功也不能证明用户完成了任务。

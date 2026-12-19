---
title: Moderation
description: Review reports, remove content and suspend users
---

Signed-in users of your <span class="-tracking-[0.075em]">wanderer</span> server can report trails, lists, summit logs, comments and user profiles. As an administrator you review these reports on a page that is served by the backend, and decide what happens to the reported content.

A report has a category (spam, illegal content, harassment, sexual content or other), an optional comment of up to 1000 characters and an optional picture. When a report is sent, the server also saves a copy of the reported content as it was at that moment. The copy lets you see what was reported even if the author changes or deletes it afterwards.

## Open the review page

The review page is part of the backend and is only available to superusers. With the default Docker configuration it is at `http://localhost:8090/moderation/` on the server. For a remote server, open an SSH tunnel as described in [Backend configuration](./) and visit that address in your browser. The PocketBase dashboard also has a **Moderation** link in its header.

The page uses the sign-in of the dashboard. If you are not signed in, it asks you to log in at the admin panel and loads by itself when you come back.

## Views and cases

The page lists reported items in three views:

- **Open** lists every item with at least one open report, the oldest report first. The view's name carries the number of cases.
- **Resolved** lists items whose reports are all resolved, the most recently resolved first. An item with any open report stays under Open.
- **Suspended** lists the users that are hidden on this server and lets you suspend a user by handle without a report.

Select an item to open its case. The case shows:

- what the content looks like now, and for each report what changed since it was sent,
- the last saved copy when the content is gone,
- every report with its category, comment, picture and reporter,
- the author, with the number of open reports on them and their content,
- the actions you can take.

New reports appear after you press **Refresh**. If a report arrives while you read a case, resolving the case closes only the reports you have seen.

## What each action does

| Action | On this server | On other servers |
| ------ | -------------- | ---------------- |
| **Resolve without action** | Closes the open reports of the case. Nothing is deleted or hidden. | Nothing. |
| **Delete trail**, **Delete list**, **Delete summit log**, **Delete comment** (content of this server) | Deletes the item and everything that belongs to it, for a trail its waypoints, photos, summit logs, comments, likes and shares. Closes the reports on it. This can't be undone. | Servers that follow the author are told to delete it, as when the author deletes it. |
| **Delete remote copy** (content of another server) | Deletes the copy and locks it, so it can't come back through a visit, a sync or a message from the other server. For a trail, the comments, summit logs and likes of users of this server and the shares of it are deleted with it. Closes the reports on it. | The original and the copies elsewhere are not touched. Servers that received a deleted local comment or summit log are told to delete it. |
| **Allow again** (on a locked copy) | Lifts the lock. Nothing is fetched at once; the copy can come back when someone opens it here or the other server sends an update. Items that were deleted with the copy do not come back. | Nothing. |
| **Suspend user** (user of this server) | The user can't sign in, open sessions and API tokens stop working. Their profile, trails, lists, comments and summit logs are hidden, and so are comments and summit logs that other people wrote on their trails. Nothing is deleted. Closes the open reports on them and their content. | Other servers are sent an update that marks the account as suspended. |
| **Suspend user** (user of another server) | Hides the user and everything from them. What they send while suspended is dropped. Follows of them by users here pause. Closes the open reports on them and their content. | Nothing is sent. |
| **Unsuspend user** | Shows the user and their content again. A local user can sign in again. | For a local user, other servers are told that the account is active again. |
| **Reopen** (on a case without open reports, in place of Resolve without action) | Opens the reports that the last decision on the case closed, one per reporter and category. It does not undo anything that was done to the content. | Nothing. |

Reporters are not told how a report was handled, and the author is not told that content was reported.

### What is final

- Deleting content can't be undone, and neither can deleting an account. Deleting a trail deletes everything that belongs to it.
- A suspension can be lifted at any time, and the content it hid shows again. What a remote user sent to your server while they were suspended was dropped and is not delivered later.
- Reports that a suspension closed stay closed after you unsuspend the user.
- A lock on a remote copy stays until you use **Allow again**. Items that were deleted together with the copy stay deleted.

### Deleting an account

A suspended user can't sign in, so they can't delete their own account. If they ask for it, delete the user in the PocketBase dashboard. This can't be undone, and other servers are told to delete the account too. Deleting an account, by the user or in the dashboard, always works: it also deletes the reports by and about the account, their pictures and the blocks involving it.

### A user suspended by their own server

A remote user can also be suspended by the server they live on. This server notices it when it next refreshes the user. They stay hidden until their server lifts it, even if you unsuspend them here. The Suspended view marks such users with **Suspended by origin server** and says that only their server can lift it.

## Reports from other servers

Other <span class="-tracking-[0.075em]">wanderer</span> servers can send a report about an account or about content on your server. Such a report appears in the review page like any other, with two differences:

- The reporter line reads **from example.com**, and the report carries the badge **Sent by server**. The badge means that the report comes from the server and not from a user of your server. If a person signed it on their server, the line reads **from example.com, sent by @name@example.com**. If the sending server is no longer known, it reads **from an unknown server**.
- The category is always **Other**, because no server sends a category.

What you should know about these reports:

- Only public accounts, trails, lists, summit logs and comments of your server can be reported this way. Everything else is dropped without an answer that says so. This includes comments and summit logs of other servers, also when they sit on a trail of your server.
- The comment can be up to 5000 characters long. A longer comment is cut. A report from a user of your server is limited to 1000 characters.
- A report that names an account together with its content becomes reports on the content only. A report that names several items becomes one report for each item, and each lands in its own case.
- Reports that name the same item and come from the same server are combined.
- Each sending server can send 10 reports per hour, and all servers together 200. The limits are fixed, can't be changed and are kept in memory, so a restart of the backend resets them. Reports over a limit are dropped.
- The email alert works as for reports of your own users.
- A report from another server never hides or removes anything by itself. You decide in the case, as for any report.

## Forwarding reports to other servers

When a user reports content of another server, the report dialog can offer to send the report to that server as well. The choice is shown only when the author lives on another server, their inbox is on that server, and the reported content is public. For content that was shared privately, the choice is not shown, and the report stays on your server.

If the user ticks the box:

- The report is saved on your server first. It is handled there like any other report.
- Your server then sends the comment of the reporter and the addresses of the account and the content to the server of the author. The name of the reporter, the saved copy of the content and the picture are never sent.
- The message is signed by the instance actor of your server. Other servers find it as `acct:example.com@example.com`, where `example.com` is the host name of your server.
- When the other server has accepted it, the report in the review page shows **Sent to example.com**.

If the other server can't be reached or answers with an error, the report stays on your server without the marker, and the message is not sent again.

## Blocks and other servers

When a user of your server blocks a user of another server, that server is told about the block. When the user unblocks, it is told that the block is taken back. Blocks made before this version was installed are not sent.

When a user of another server blocks a user of your server, your server stores the block and acts on it:

- The follows between the two end and don't come back when the block is lifted.
- The user of your server still sees the public content of the blocker.
- Comments, likes and summit logs of the user on the content of the blocker stay on your server and are not delivered to the blocker's server.
- A follow request from the user stays **Requested**.
- Notifications and feed entries from the blocker to the user stop.
- Shares between the two are removed in both directions.

Each server can send 100 blocks per hour, and all servers together 1000. A block over a limit is answered with a request to send it again later, so it isn't lost. Like the report limits, these are fixed and kept in memory.

Blocks and reports are not shown in the outbox of your server and are not written to the logs.

## Email alerts

When reports arrive, <span class="-tracking-[0.075em]">wanderer</span> sends an email to every superuser that has an email address:

- The first report in an empty queue is mailed at once.
- After that, at most one email an hour is sent, and only when new reports arrived since the last one. A queue that nobody touches does not cause reminders.
- The email contains the number of new reports, the number of open reports and a link to the review page. It contains no names, titles, categories or comments.

Sending email needs working [SMTP settings](./smtp/). While SMTP is off, nothing is sent, and the review page shows a notice. Reports that arrive meanwhile are included in the next email after you switch SMTP on.

The link in the email is built from the environment variable `POCKETBASE_ADMIN_URL`, which is the address under which the superusers reach the backend, for example `https://backend.example.com`. Without it the link is `http://localhost:8090/moderation/`, which works from the server itself or through an SSH tunnel, and the email says so.

The hourly check is the cron job `report-digest`. It runs every five minutes and can also be started from the Crons page of the PocketBase dashboard.

## What is kept and for how long

- A report, with its category, comment, status and outcome, is kept until the account of the reporter or the account that was reported is deleted. Then the report is deleted with it.
- The saved copy of the content and the picture of the reporter are deleted 30 days after the report was resolved. The case then says that nothing is left to compare. A report that is open keeps both.
- The deletion runs daily at 03:30 UTC as the cron job `report-retention`.

## Limits

- A suspension of a user of this server is announced to other servers with an update. Servers that do not understand it, for example servers on older wanderer versions or other software, and servers that could not be reached keep showing the copies they already have until they refresh the account.
- What a suspended remote user sends is dropped and not delivered later, also after you unsuspend them.
- Photo and GPX files are stored under addresses that anyone who has the address can open. Suspending a user or deleting a trail hides the content in <span class="-tracking-[0.075em]">wanderer</span>, but a file stays reachable for somebody who knows its address, as for any content that was public.
- A suspended user can't delete their own account. You delete it in the dashboard, as described above.
- The email alert depends on your mail server. A message the mail server refuses is not sent again, and the next one is sent when new reports arrive.

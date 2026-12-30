# M12i: nobody presses the button for nothing

**What happened (2026-12-30):** a follower pressed «ابعتلي الملف» six seconds after our message. Nothing came, and the
log has no line for it, not even «فشل». `give` writes a line for every press it finishes, so either Meta never told
us, or the run died before it wrote. A lost comment is found by the sweep; a lost press was found by nobody.

**Decided with the user:** no checking that goes on forever. It would eat the free limits of Cloudflare and D1.

**The change**
- `lostPresses` in the worker. Only when somebody got a message with a button from us: a look 5 minutes, 30 minutes,
  2, 8, 23 and 46 hours after it (`LOOKS`). Nobody waiting: no request to Instagram, and nothing written. The log has
  an index on its time for this, so a look for who is waiting reads a few rows.
- One request reads the newest 25 chats. A press is theirs, came after our last message, has the words of a button of
  ours before it, and is 3 minutes old at least (the webhook gets its chance) and less than 23 hours (Meta takes no message after 24).
- A button is ours, and for that reel, when the log has a line for that person at its time. The answer goes through
  `give`, like any press. If Meta tells us within an hour after all, it is the same press and nothing is sent.
- Three tries at most. Whatever fails in here, the comments go on as they did.
- It never writes when the last message is ours: answered by the service, or by the user by hand.
- What the service itself says about a failure is kept in Cloudflare's own log (`observability`), without requests and
  addresses: those can hold keys. No D1.
- VERSION 21.

**Not in it:** Facebook. How it lists a press in a chat could not be seen with the keys at hand.

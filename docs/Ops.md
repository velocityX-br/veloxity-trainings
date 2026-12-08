


1. 监控actor 恢复和创建的过程
```
❯ kubectl -n ate-system logs atelet-pj5tf -c atelet --since=2m 2>&1 | grep -iE "actor|resume|create" | tail -5
{"time":"2026-11-14T14:31:31.097370756Z","level":"INFO","msg":"filecache: hit","key":"sha256:f702ae92ad7a0c4134be34ca23f52966dbb696db0c0f5b8ec439210ab2cd7c6a","dst":"/var/lib/ate/actors/8fdb913a-c48f-4546-8f87-1fab263ff8ca/sandbox-assets/gvisor","attempt":0,"trace_id":"6365456d54284afc1716c8c67736364b","span_id":"1c52cde78d5911df","trace_flags":"01"}
```


2. 通过trace ID 查看actor 从suspend 恢复成running

```
这是 Actor 从 suspend 恢复成 running 的全过程（trace_id=20ac4691），全程只花了 约 0.35 秒。 
     一次 UI 会话的底层事件流（running 路径）                                                                                                                                                                                                                                           
                                                                                                                                                                                                                                                                                                            
     你在 UI 点"发送"                                                                                                                                                                                                                                                                                       
           │                                                                                                                                                                                                                                                   ▄                                            
           ▼  control-plane 收到请求 → ingress 触发 → 命令 atelet 恢复该 session 的 Actor                                                                                                                                                                      █                                            
     ┌─────────────────────────────────────────────────────────┐                                                                                                                                                                                               █                                            
     │ 14:33:40.570  filecache hit → manifest.json    快照清单   │                                                                                                                                                                                             █                                            
     │ 14:33:40.578  filecache hit → pages_meta.img   内存页元数据│                                                                                                                                                                                      ─┐█                                            
     │ 14:33:40.578  filecache hit → fscheckpoint.pb  文件系统检查点│  ← 全部"命中"                                                                                                                                                                          ┤ █                                            
     │ 14:33:40.579  filecache hit → multitar.img     文件系统数据 │     本地缓存，                                                                                                                                                                          ─┐█                                            
     │ 14:33:40.579  filecache hit → pages.img        内存页镜像   │     不走网络                                                                                                                                                                            ┤┤█                                            
     │ 14:33:40.579  filecache hit → gvisor           沙箱运行时   │  ← 你问的那条                                                                                                                                                                             █                                            
     │ 14:33:40.588  Image cache hit                  容器镜像命中 │                                                                                                                                                                                         ─┘▀                                            
     └─────────────────────────────────────────────────────────┘                                                                                                                                                                                                                                            
           │                                                                                                                                                                                                                                                                                                
           ▼  所有资产就位                                                                                                                                                                                                                                   ─┤                                             
       14:33:40.923  Restore timing breakdown   ← Actor 恢复完成 = running                                                                                                                                                                                   ─┘                                             
       14:33:40.923  Handle RPC /Restore        ← atelet 回报控制面：Actor 已起                                                                                                                                                                              ─┘                                             
           │                                                                                                                                                                                                                                                 ┤┘                                             
           ▼  Actor 在 running 状态执行你的任务（调 HAI Proxy 的 gpt-5.5，返回回复）                                                                                                                                                                         ┐                                              
           │                                                                                                                                                                                                                                                                                                
           ▼  任务完成、会话 idle 约 2 秒后 → Checkpoint（存快照）→ 自动 suspend                                                                                                                                                                             ┘┤                                             
       14:33:42.650  Checkpoint timing breakdown  (trace 4768f592，另一条 trace)
       

                                                                                                          ┘┤     
```

3. 


```
    securityContext:                                                                                                                                                                                                     
      allowPrivilegeEscalation: false                                                                                                                                                                                       
      capabilities:                                                                                                                                                                                                      
        add:                                                                                                                                                                                                              
        - CHOWN                                                                                                                                                                                                           
        - DAC_OVERRIDE                                                                                                                                                                                                    
        - FOWNER                                                                                                                                                                                                          
        - FSETID                                                                                                                                                                                                          
        drop:                                                                                                                                                                                                             
        - ALL                                                                                                                                                                                                             
      runAsGroup:0                                                                                                                                                                                                        
      runAsUser: 0
```
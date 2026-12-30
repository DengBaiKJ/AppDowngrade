/*
 * appstored 侧追踪：观察 MuffinStore 发起的购买有没有到达守护进程、
 * 参数是什么、最终是不是走 LSApplicationWorkspace installApplication。
 *
 * 用法（PID 用 frida-ps -D <UDID> | grep appstored 取）：
 *   frida -D <UDID> -p <appstored pid> -l asd_trace.js
 *
 * 只读观察，不修改参数、不拦截返回。
 * 注意：ASDPurchaseManager / ASDPurchase / PurchaseService 在 appstored 里，
 *       不在 itunesstored（iOS 16.3.1 实测）。
 */
'use strict';

var TAG = 'ASD';

function log(tag, msg) {
    console.log('[' + TAG + '] ' + tag + ': ' + msg);
}

function describe(ptr) {
    try {
        return new ObjC.Object(ptr).toString();
    } catch (e) {
        return '<unreadable ' + e.message + '>';
    }
}

function logPurchase(tag, ptr) {
    try {
        var p = new ObjC.Object(ptr);
        log(tag, p.toString());
        ['itemID', 'itemName', 'bundleID', 'buyParameters', 'isUpdate',
         'isBackgroundUpdate', 'isRedownload', 'createsJobs', 'purchaseID',
         'clientID', 'purchaserDSID'].forEach(function (key) {
            try {
                var v = p.valueForKey_(key);
                if (v) log('  ' + key, v.toString());
            } catch (e) { /* 字段不存在 */ }
        });
    } catch (e) {
        log('ERR', tag + ': ' + e.message);
    }
}

var hooked = {};

function hookWhenReady(className, selector, enter, leave) {
    var key = className + ' -' + selector;
    var tries = 0;
    var timer = setInterval(function () {
        tries++;
        var cls = ObjC.classes[className];
        if (!cls && tries < 100) return; // 10 秒内等待类加载
        clearInterval(timer);
        if (!cls) {
            log('SKIP', key + ' (class not loaded)');
            return;
        }
        var method = cls['- ' + selector];
        if (!method) {
            log('SKIP', key + ' (selector not found)');
            return;
        }
        if (hooked[key]) return;
        hooked[key] = true;
        Interceptor.attach(method.implementation, {
            onEnter: function (args) {
                try {
                    if (enter) enter(args, this);
                } catch (e) {
                    log('ERR', key + ' enter: ' + e.message);
                }
            },
            onLeave: function (retval) {
                try {
                    if (leave) leave(retval, this);
                } catch (e) {
                    log('ERR', key + ' leave: ' + e.message);
                }
            }
        });
        log('HOOK', key);
    }, 100);
}

// ---- ASDPurchaseManager：购买入口 ----
hookWhenReady('ASDPurchaseManager', 'startPurchase:withResultHandler:',
    function (args) {
        log('ASDPurchaseManager.startPurchase:withResultHandler:', 'called');
        logPurchase('  purchase', args[2]);
        log('  resultHandler', args[3]);
    });

hookWhenReady('ASDPurchaseManager', 'startPurchase:withReplyHandler:',
    function (args) {
        log('ASDPurchaseManager.startPurchase:withReplyHandler:', 'called');
        logPurchase('  purchase', args[2]);
        log('  replyHandler', args[3]);
    });

hookWhenReady('ASDPurchaseManager', 'processPurchase:withResponseHandler:',
    function (args) {
        log('ASDPurchaseManager.processPurchase:withResponseHandler:', 'called');
        logPurchase('  purchase', args[2]);
    });

// ---- PurchaseService：对话框/确认流程 ----
hookWhenReady('PurchaseService', 'startPurchase:withReplyHandler:',
    function (args) {
        log('PurchaseService.startPurchase:withReplyHandler:', 'called');
        logPurchase('  purchase', args[2]);
        log('  replyHandler', args[3]);
    });

hookWhenReady('PurchaseService', 'processPurchase:withReplyHandler:',
    function (args) {
        log('PurchaseService.processPurchase:withReplyHandler:', 'called');
        logPurchase('  purchase', args[2]);
    });

// 出现这个调用 = 购买过程中弹了需要用户操作的确认对话框
hookWhenReady('PurchaseService',
    'notifyDialogCompleteForPurchaseID:result:selectedButton:withResultHandler:',
    function (args) {
        log('PurchaseService.notifyDialogComplete', 'called');
        log('  purchaseID', describe(args[2]));
        log('  result', args[3]);
        log('  selectedButton', args[4]);
    });

// ---- 最终安装入口：看是不是和我们一样、以及返回值和 NSError ----
hookWhenReady('LSApplicationWorkspace', 'installApplication:withOptions:error:',
    function (args) {
        this.errorPtr = args[4];
        log('LSWorkspace.installApplication', 'called');
        log('  app', describe(args[2]));
        log('  options', describe(args[3]));
    },
    function (retval) {
        log('LSWorkspace.installApplication =>', 'BOOL=' + retval.toInt32());
        try {
            if (this.errorPtr && !this.errorPtr.isNull()) {
                var errObj = this.errorPtr.readPointer();
                if (!errObj.isNull()) {
                    var err = new ObjC.Object(errObj);
                    log('  NSError', err.domain() + ' code=' + err.code() +
                        ' desc=' + err.localizedDescription());
                }
            }
        } catch (e) {
            log('ERR', 'read NSError: ' + e.message);
        }
    });

log('READY', 'asd_trace loaded on pid ' + Process.id);

/*
 * MuffinStore 客户端侧追踪：观察 StoreKitUI 的降级/购买请求。
 *
 * 用法：
 *   frida -D <UDID> -f dev.mineek.muffinstore -l mfs_trace.js
 *   frida -D <UDID> -n MuffinStore -l mfs_trace.js
 *
 * 只读观察，不修改参数、不拦截返回。
 */
'use strict';

var TAG = 'MFS';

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

var hooked = {};

function hookWhenReady(isClassMethod, className, selector, enter, leave) {
    var key = className + (isClassMethod ? ' +' : ' -') + selector;
    var tries = 0;
    var timer = setInterval(function () {
        tries++;
        var cls = ObjC.classes[className];
        if (!cls && tries < 100) return;
        clearInterval(timer);
        if (!cls) {
            log('SKIP', key + ' (class not loaded)');
            return;
        }
        var method = cls[(isClassMethod ? '+ ' : '- ') + selector];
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

// 1) buyParams 最早出现的地方：initWithLookupDictionary:
hookWhenReady(false, 'SKUIItemOffer', 'initWithLookupDictionary:', function (args) {
    var dict = new ObjC.Object(args[2]);
    log('SKUIItemOffer.lookup', dict.toString());
    try {
        var bp = dict.objectForKey_('buyParams');
        if (bp) log('  buyParams', bp.toString());
    } catch (e) { /* ignore */ }
});

// 2) item 本身：lookup 字典，以及后续 KVC 写入的 _itemOffer / _itemKindString / _versionIdentifier
hookWhenReady(false, 'SKUIItem', 'initWithLookupDictionary:', function (args) {
    log('SKUIItem.lookup', describe(args[2]));
});

hookWhenReady(false, 'SKUIItem', 'setValue:forKey:', function (args) {
    log('SKUIItem.setValue', describe(args[3]) + ' = ' + describe(args[2]));
});

// 3) 把 SKUIItem 变成购买对象，再发起购买
hookWhenReady(false, 'SKUIItemStateCenter', '_newPurchasesWithItems:', function (args) {
    log('SKUIItemStateCenter._newPurchasesWithItems', 'items=' + describe(args[2]));
}, function (retval) {
    log('SKUIItemStateCenter._newPurchasesWithItems =>', describe(retval));
});

hookWhenReady(false, 'SKUIItemStateCenter',
    '_performPurchases:hasBundlePurchase:withClientContext:completionBlock:',
    function (args) {
        log('SKUIItemStateCenter._performPurchases',
            'purchases=' + describe(args[2]));
        log('  clientContext', describe(args[4]));
        log('  completionBlock', args[5]);
    });

hookWhenReady(false, 'SKUIItemStateCenter',
    '_performSoftwarePurchases:withClientContext:completionBlock:',
    function (args) {
        log('SKUIItemStateCenter._performSoftwarePurchases',
            'purchases=' + describe(args[2]));
    });

// 4) 两个单例，确认 StoreKitUI 上下文正常创建
hookWhenReady(true, 'SKUIItemStateCenter', 'defaultCenter', function () {
    log('SKUIItemStateCenter.defaultCenter', 'called');
});

hookWhenReady(true, 'SKUIClientContext', 'defaultContext', function () {
    log('SKUIClientContext.defaultContext', 'called');
});

log('READY', 'mfs_trace loaded; waiting for StoreKitUI classes');

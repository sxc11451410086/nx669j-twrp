#!/system/bin/sh
ui_print "- twrp_switch for NX669J"
set_perm_recursive $MODPATH 0 0 0755 0644
set_perm $MODPATH/action.sh 0 0 0755
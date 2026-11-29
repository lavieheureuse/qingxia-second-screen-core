# é’åŒ£å‰¯å±å†…æ ¸ï¼ˆqingxia-second-screen-coreï¼‰

æœ¬ä»“åº“æ˜¯ [sidebandstudio/EternalMonitor](https://github.com/sidebandstudio/EternalMonitor)ï¼ˆMITï¼‰çš„åˆ†å‰ï¼Œ
å”¯ä¸€ç”¨é€”ï¼šæ„å»ºå¹¶æ‰“åŒ… Windows ä¸»æœºç«¯ï¼Œä¾›è½»åŒ£ï¼ˆElectron å·¥å…·ç®±ï¼‰çš„ã€ŒiPad å‰¯å±ã€æ’ä»¶ä½¿ç”¨ã€‚
å·¥ä½œåˆ†æ”¯ä¸º `qingxia`ï¼ŒåŸºäºä¸Šæ¸¸ tag `v0.3.6`ã€‚

## ç›¸å¯¹ä¸Šæ¸¸çš„æ”¹åŠ¨

- CIï¼šæ–°å¢ `.github/workflows/qx-core.yml`ï¼ˆwindows-2022ï¼Œæµ‹è¯• + release æ„å»ºï¼‰ï¼›
  åˆ é™¤ä¾èµ–ä¸Šæ¸¸å¯†é’¥çš„ `release.yml`ã€`nightly.yml`ã€`testflight.yml`ã€`beta-installer.yml`ã€‚

- æ•°æ®ç›®å½•ï¼š`settings::app_data_dir()` æ”¯æŒç¯å¢ƒå˜é‡ `ETERNAL_APP_DATA_DIR`ï¼ˆéç©ºæ—¶ç›´æ¥ä½œä¸ºæ•°æ®ç›®å½•ï¼Œä¸æ‹¼ `EternalMonitor`ï¼‰ï¼Œé¿å…ä¸å·²å®‰è£…çš„åŸç‰ˆäº’ç›¸å¹²æ‰°ã€‚

- è®¡åˆ’ä»»åŠ¡æ”¹å `Qingxia SecondScreen VDD Enable/Disable`ï¼ˆ`vdd.rs` å¸¸é‡ä¸æµ‹è¯•ï¼‰ï¼Œé˜²ç«å¢™è§„åˆ™æ”¹å `Qingxia SecondScreen Host UDP`ï¼ˆ`firewall_fix.rs::ALLOW_NAME`ï¼Œå…¶æµ‹è¯•æ”¹ä¸ºæ ¸å¯¹ `installer/qingxia/install-driver.ps1`ï¼‰ï¼›`firewall.rs` ä¸­çš„æµ‹è¯•ä»æ¨¡æ‹Ÿä¸Šæ¸¸ .issï¼Œæœªæ”¹ã€‚
- æ–°å¢ `installer/qingxia/install-driver.ps1`ã€`uninstall-driver.ps1`ï¼ˆç®¡ç†å‘˜è¿è¡Œï¼Œæ›¿ä»£ Inno å®‰è£…å™¨ï¼›ç»“æœå†™å…¥ `-ResultFile` JSONï¼‰ï¼Œé™æ€æ£€æŸ¥ `scripts/test_qingxia_scripts.py` å·²åŠ å…¥ qx-core.ymlã€‚
- `installer/scripts/vdd-tasks-remove.ps1` æ–°å¢ `-TaskNamePrefix` å‚æ•°ï¼ˆé»˜è®¤å€¼ä¿æŒä¸Šæ¸¸ï¼‰ã€‚
- å®‰å…¨åŠ å›ºï¼šinstall-driver.ps1 æŠŠè¾…åŠ©è„šæœ¬å¤åˆ¶åˆ°å—ä¿æŠ¤çš„ `%ProgramData%ingxiaSecondScreenscripts\`\ï\¼\ˆ\ç\»\§\æ\‰\¿\å\…\³\é\—\­\ï\¼\ŒSYSTEM\/Administrators\ \å\®\Œ\å\…\¨\æ\\§\å\ˆ\¶\ï\¼\ŒUsers\ \å\\ª\è\¯\»\æ\‰\§\è\¡\Œ\ï\¼\‰\ï\¼\ŒSYSTEM\ \è\®\¡\å\ˆ\’\ä\»\»\å\Š\¡\å\\ª\æ\‰\§\è\¡\Œ\è\¯\¥\å\‰\¯\æ\œ\¬\ï\¼\›\é\©\±\å\Š\¨\å\½\’\å\±\\æ\ \‡\è\®\°\ä\¹\Ÿ\å\­\˜\æ\”\¾\å\œ\¨\è\¯\¥\ç\›\®\å\½\•\ï\¼\ˆ\`\-Marker\`\ \å\\‚\æ\•\°\å\Š\ \å\…\¥\ \`vdd\-driver\-remove\.ps1\`\/\`vdd\-driver\-repair\.ps1\`\ï\¼\Œ\é\»\˜\è\®\¤\å\€\¼\ä\¿\\æ\Œ\\ä\¸\Š\æ\¸\¸\ï\¼\‰\ï\¼\›\å\®\‰\è\£\…\å\¤\±\è\´\¥\æ\—\¶\ä\»\\ä\¼\š\å\…\³\é\—\­\è\™\š\æ\‹\Ÿ\æ\˜\¾\ç\¤\º\å\¹\¶\æ\£\€\æ\Ÿ\¥\æ\˜\¾\ç\¤\º\å\¸\ƒ\å\±\€\ï\¼\›\å\\¸\è\½\½\è\„\š\æ\œ\¬\æ\œ\€\å\\\å\ˆ\ \é\™\¤\è\¯\¥\ç\›\®\å\½\•\ã\€\‚\
\
\ï\¼\ˆ\å\\\ç\»\­\æ\”\¹\å\Š\¨\è\¯\·\å\œ\¨\æ\­\¤\è\¿\½\å\Š\ \ï\¼\‰

## åˆå¹¶ä¸Šæ¸¸

```
git fetch upstream --tags
git merge <tag>
```

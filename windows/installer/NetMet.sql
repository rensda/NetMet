-- What wixl cannot express. One statement per line; package.sh runs them on the finished NetMet.msi.
INSERT INTO `LaunchCondition` (`Condition`, `Description`) VALUES ('Installed OR CURRENTBUILD >= 22000', 'NetMet braucht Windows 11.')
-- Remove an older version before the new files arrive, not after.
UPDATE `InstallExecuteSequence` SET `Sequence` = 1501 WHERE `Action` = 'RemoveExistingProducts'
-- Close NetMet before Windows Installer looks for files in use. 66: run the program from the Binary table, wait, ignore its exit code.
INSERT INTO `CustomAction` (`Action`, `Type`, `Source`, `Target`) VALUES ('StopNetMet', 66, 'Helper', 'stop')
INSERT INTO `InstallExecuteSequence` (`Action`, `Sequence`) VALUES ('StopNetMet', 1390)
-- Remove settings and autostart, but keep them during an upgrade, which also uninstalls the older version.
INSERT INTO `CustomAction` (`Action`, `Type`, `Source`, `Target`) VALUES ('Cleanup', 66, 'Helper', 'cleanup [UILevel]')
INSERT INTO `InstallExecuteSequence` (`Action`, `Condition`, `Sequence`) VALUES ('Cleanup', 'REMOVE="ALL" AND NOT UPGRADINGPRODUCTCODE', 6610)
-- Start NetMet, also after a silent update. 210: run the installed program and do not wait for it.
INSERT INTO `CustomAction` (`Action`, `Type`, `Source`, `Target`) VALUES ('StartNetMet', 210, 'NetMet.exe', '')
INSERT INTO `InstallExecuteSequence` (`Action`, `Condition`, `Sequence`) VALUES ('StartNetMet', 'NOT REMOVE', 6620)

# Simulator test results

## Failing
- `se3-dark-default/LargestTextAccessibilityTests.testLargestTextKeyControlsAreLabelledAndReachable`
- `se3-dark-default/MultiStopNightTests.testFourStopNightWithPhotosAndTags`
- `se3-dark-default/OfflineMidLogTests.testNightLoggedOfflineIsKeptAndTheAppRecovers`
- `se3-dark-default/PermissionsDeniedTests.testAppWorksWithLocationContactsAndPhotosDenied`
- `se3-dark-default/PowerUserTests.testPowerUserBrowsesEditsAndReranks`
- `se3-light-ax-xl/LargestTextAccessibilityTests.testLargestTextKeyControlsAreLabelledAndReachable`
- `se3-light-ax-xl/MultiStopNightTests.testFourStopNightWithPhotosAndTags`
- `se3-light-ax-xl/PermissionsDeniedTests.testAppWorksWithLocationContactsAndPhotosDenied`
- `se3-light-default/MultiStopNightTests.testFourStopNightWithPhotosAndTags`
- `se3-light-default/PermissionsDeniedTests.testAppWorksWithLocationContactsAndPhotosDenied`
- `se3-light-default/PowerUserTests.testPowerUserBrowsesEditsAndReranks`

### se3-dark-default
```
cell: se3-dark-default
FAIL LargestTextAccessibilityTests.testLargestTextKeyControlsAreLabelledAndReachable
FAIL MultiStopNightTests.testFourStopNightWithPhotosAndTags
PASS NewUserFirstNightTests.testNewUserSignsUpLogsRanksAndSeesTheReveal
FAIL OfflineMidLogTests.testNightLoggedOfflineIsKeptAndTheAppRecovers
FAIL PermissionsDeniedTests.testAppWorksWithLocationContactsAndPhotosDenied
FAIL PowerUserTests.testPowerUserBrowsesEditsAndReranks
FAIL PrivateAccountTests.testPrivateAccountHandlesRequestsAndSwitchesPublic
result: 1 passed, 6 failed (TEST FAILED)
```

### se3-light-ax-xl
```
cell: se3-light-ax-xl
result: 0 passed, 0 failed (NO RESULT)
```

### se3-light-default
```
cell: se3-light-default
FAIL LargestTextAccessibilityTests.testLargestTextKeyControlsAreLabelledAndReachable
FAIL MultiStopNightTests.testFourStopNightWithPhotosAndTags
PASS NewUserFirstNightTests.testNewUserSignsUpLogsRanksAndSeesTheReveal
PASS OfflineMidLogTests.testNightLoggedOfflineIsKeptAndTheAppRecovers
FAIL PermissionsDeniedTests.testAppWorksWithLocationContactsAndPhotosDenied
FAIL PowerUserTests.testPowerUserBrowsesEditsAndReranks
PASS PrivateAccountTests.testPrivateAccountHandlesRequestsAndSwitchesPublic
result: 3 passed, 4 failed (TEST FAILED)
```

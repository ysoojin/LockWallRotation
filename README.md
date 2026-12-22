# LockWallRotation v0.3.10

iOS 17.0, iPhone 14 Pro Max, RootHide Dopamine용 잠금화면 배경화면 예약 트윅입니다.

## 기능
- 배경화면 선택 → 시작 시각 → 종료 시각 (24시간제 시·분 다이얼)
- 사진별 매일 반복 예약, 랜덤 또는 순차 자동 선택
- 종료 시각 이후에도 다음 예약까지 마지막 배경화면 유지
- 자정을 넘는 예약과 중복 시간대 검사
- 사진 보관함에서 직접 가져오기
- 잠금화면과 상단 쓸어내리기 전환용 배경화면 표시
- 원래 시스템 배경화면 파일과 홈화면 배경은 수정하지 않음

## 설치
[Releases](https://github.com/ysoojin/LockWallRotation/releases)에서 RootHide용 .deb를 받아 설치하고 Respring하세요.
기존 AutoWall과 동시에 사용하지 마세요. 기존 LockWallRotation 설정 및 사진은 유지됩니다.

## 사용
설정 → LockWallRotation → 배경화면 예약에서 사진, 시작 시각, 종료 시각을 선택합니다.
종료 시각이 시작보다 빠르면 다음 날 종료하며, 같으면 24시간 예약입니다.
자동 선택 예약은 변경 순서 설정에 따라 랜덤 또는 파일명 순차로 변경합니다.
사진은 배경화면 관리에서 가져오거나 Filza의 /var/mobile/Media/LockWallRotation/Photos 폴더에 추가할 수 있습니다.

## v0.3.9
- v0.3.8 예약 및 화면 표시 동작 유지
- 개발용 화면 계층 및 시간 상태 진단 기록 제거
- GitHub Releases에 검증된 RootHide 패키지 게시

## v0.3.10
- 시작 및 종료 시각의 시·분 다이얼을 양방향으로 순환합니다. 23↔00시, 59↔00분이 연결됩니다.
- 예약 동작과 AOD 표시 방식은 변경하지 않습니다.

## 알려진 제한
- iPhone 14 Pro Max 및 iOS 17.0에서 시간 예약과 기존 배경 겹침 해결을 실기기로 확인했습니다.
- AOD는 예약 시각에 이미지가 적용되어도 iOS의 화면 갱신 주기 때문에 약 1분 늦게 표시될 수 있습니다. 절전 제한을 해제하거나 화면을 강제로 깨우지 않습니다.
- 화면이 완전히 꺼졌거나 잠금화면이 숨겨진 동안에는 정시 표시가 보장되지 않습니다.
- 다른 iOS 버전 및 기기 호환성은 확인되지 않았습니다.

## 빌드
macOS의 RootHide Theos에서:
```sh
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
```
GitHub Actions에서 C 테스트, DEB 빌드 및 아키텍처 검증을 거쳐 릴리스 패키지를 게시합니다.

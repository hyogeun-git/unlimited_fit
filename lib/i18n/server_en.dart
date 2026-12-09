// 서버(Supabase)에서 만든 한국어 문구의 영어 (오류 메시지 · 알림)
// 서버 쪽 문구를 새로 만들면 여기에도 추가해 주세요.

/// 문구 그대로 (또는 문장 안에 들어 있으면 그 부분만) 바꿈
const serverExact = <String, String>{
  // 오류 메시지
  '거절된 신청은 7일 뒤': 'A declined request can be sent again 7 days later',
  '기간이 지난 초대 코드예요. 코치에게 새 코드를 받아 주세요.':
      'This invite code has expired. Please get a new code from your coach.',
  '내 요금제가 아니에요.': 'This is not your plan.',
  '내 코칭 신청이 아니에요.': 'This is not your coaching request.',
  '내가 만든 초대 코드는 쓸 수 없어요.': "You can't use your own invite code.",
  '내가 올린 영상만 지울 수 있어요.': 'You can only delete videos you uploaded.',
  '대화방을 찾을 수 없어요.': 'Chat room not found.',
  '로그인이 필요해요.': 'Please log in.',
  '애슬릿 기록이 있는 날은 지울 수 없어요.':
      "Days with athlete logs can't be deleted.",
  '애슬릿 기록이 있는 종목은 지울 수 없어요. (내용 수정은 가능해요)':
      "Exercises with athlete logs can't be deleted. (You can still edit them.)",
  '애슬릿 기록이 있는 프로그램은 지울 수 없어요. 대신 숨기기를 사용해 주세요.':
      "Programs with athlete logs can't be deleted. Please hide it instead.",
  '요금제가 선택되지 않았어요.': 'No plan selected.',
  '요금제를 찾을 수 없어요.': 'Plan not found.',
  '이 코치에게는 신청할 수 없어요.': "You can't apply to this coach.",
  '이 코치의 요금제가 아니에요.': "This is not this coach's plan.",
  '이미 사용된 초대 코드예요.': 'This invite code has already been used.',
  '종료 사유를 입력해 주세요.': 'Please enter a reason for ending.',
  '진행 중이거나 예정인 프로그램은 프로그램이 끝나거나 코칭이 종료된 뒤에 지울 수 있어요. 지금은 숨기기를 사용해 주세요.':
      'Ongoing or upcoming programs can be deleted after they finish or coaching ends. Please hide it for now.',
  '초대 코드를 찾을 수 없어요.': 'Invite code not found.',
  '코치가 수락한 뒤에 결제할 수 있어요.':
      'You can pay after the coach accepts.',
  '코치만 신청을 수락하거나 거절할 수 있어요.':
      'Only the coach can accept or decline a request.',
  '코칭 관계가 있거나 코치로 활동 중인 사람에게만 메시지를 보낼 수 있어요.':
      'You can only message people you have a coaching relationship with, or active coaches.',
  '코칭 중인 애슬릿이 있어요. 코치 모드에서 코칭을 먼저 종료해 주세요.':
      'You still have athletes in coaching. Please end coaching in coach mode first.',
  '프로그램을 찾을 수 없어요.': 'Program not found.',
  '초대 코드로 시작': 'Started with invite code',
  '📷 사진': '📷 Photo',
  '내가 받은 후기가 아니에요.': 'This review is not for you.',
  '🎬 영상': '🎬 Video',

  // 알림 제목
  '새 코칭 신청': 'New coaching request',
  '코칭이 시작됐어요': 'Coaching has started',
  '코칭 신청이 거절됐어요': 'Coaching request declined',
  '코칭 신청이 취소됐어요': 'Coaching request canceled',
  '코칭이 종료됐어요': 'Coaching has ended',
  '초대를 수락했어요': 'Invite accepted',
  '새 운동 영상': 'New workout video',
  '새 피드백': 'New feedback',
  '새 프로그램': 'New program',
  '프로그램이 수정됐어요': 'Program updated',
  '결제 완료': 'Payment complete',
  '식단 목표가 생겼어요': 'New nutrition target',
  '식단 목표가 바뀌었어요': 'Nutrition target updated',
  '정면·대각선 영상이라 관절 각도는 숨겼어요. 각도는 옆에서 찍은 영상에서만 정확해요.': 'Front/diagonal video, so joint angles are hidden. Angles are only accurate in side-view videos.',
  '원판 크기를 다시 표시해 주세요.': 'Please mark the plate size again.',
  '정면·대각선 영상이라 관절 각도는 기본으로 숨겼어요. "각도(참고용)"를 켜면 볼 수 있지만 실제와 다를 수 있어요.': 'Front/diagonal video, so joint angles are hidden by default. Turn on "Angles (reference)" to see them, but they may differ from reality.',
  '스켈레톤은 옆에서 찍은 영상만 분석해요. 바 경로·속도는 그대로 볼 수 있어요.': 'The skeleton is only analyzed for side-view videos. Bar path and speed are still available.',
  '옆모습이 아닌 것 같아요. 정확히 옆에서 찍으면 관절 각도가 더 정확해요.': "This doesn't look like a side view. Filming exactly from the side makes joint angles more accurate.",
  '종목을 다시 골라 주세요.': 'Please choose the exercise again.',
  '카메라 방향을 다시 골라 주세요.': 'Please choose the camera direction again.',
  '⌛ 영상 보관 기간 안내': '⌛ Video retention notice',
  '추적할 곳을 다시 골라 주세요.': 'Please choose what to track again.',
  '속도 기준을 다시 골라 주세요.': 'Please choose the speed reference again.',
  '원판 지름은 10~60cm 사이로 적어 주세요.': 'Enter a plate diameter between 10 and 60 cm.',
  '선수 키 정보가 없어 상대 속도로 분석했어요. 신체 정보에 키를 적으면 m/s로 볼 수 있어요.': 'No athlete height on file, so it was analyzed as relative speed. Add height in body info to get m/s.',
  '몸이 잘 안 보여 키로 거리를 잴 수 없었어요. 상대 속도로 분석했어요.': "The body wasn't visible enough to use height as a ruler, so it was analyzed as relative speed.",
  '정면이 아닌 것 같아요. 정확히 정면에서 찍으면 좌우 대칭 값이 더 정확해요.': "This doesn't look like a front view. Filming straight from the front makes symmetry values more accurate.",
  '렙을 찾지 못했어요. 추적한 곳이 위아래로 움직이는 장면이 잘 보이게 찍어 주세요.': "Couldn't find any reps. Film so the tracked point's up-and-down movement is clearly visible.",
  '몸이 잘 안 보여 움직이는 관절을 찾지 못했어요. "움직이는 지점"으로 직접 찍어 주세요.': "The body wasn't visible enough to find a moving joint. Please tap a point to track instead.",
  '스켈레톤 분석 도구(ultralytics)가 없어 관절을 따라갈 수 없어요.': "The skeleton tool (ultralytics) isn't installed, so joints can't be tracked.",
  '따라갈 곳을 찾지 못했어요. 영상에서 가장 크게 움직이는 곳을 찍고 다시 분석해 주세요.': "Couldn't find anything to track. Tap the part that moves the most and analyze again.",
  '정면·후면이 아닌 것 같아요. 정확히 앞이나 뒤에서 찍으면 좌우 대칭 값이 더 정확해요.': "This doesn't look like a front or back view. Filming straight from the front or back makes symmetry values more accurate.",
  '📊 영상 분석 완료': '📊 Video analysis done',
  '영상 분석 실패': 'Video analysis failed',
  '스켈레톤과 바 경로·속도를 확인해 보세요.': 'Check the skeleton, bar path and speed.',
  '원판이 잘 보이게 옆에서 찍은 영상으로 다시 시도해 주세요.': 'Try again with a side-view video where the plate is clearly visible.',
  '이 영상은 분석할 수 없어요.': "This video can't be analyzed.",
  '원판 가운데를 영상에서 눌러 주세요.': 'Tap the center of the plate in the video.',
  '원판 테두리를 찾지 못해 크기를 추정했어요. 속도 값이 덜 정확할 수 있어요.': "Couldn't find the plate edge, so its size was estimated. Speeds may be less accurate.",
  '중간에 원판을 놓쳤어요. 원판이 가려지지 않게 옆에서 찍어 주세요.': 'Lost track of the plate midway. Film from the side so the plate stays visible.',
  '렙을 찾지 못했어요. 바가 위아래로 움직이는 장면이 옆에서 보이게 찍어 주세요.': "Couldn't find any reps. Film from the side so the bar's up-and-down movement is visible.",
  '스켈레톤 분석 도구(ultralytics)가 없어 바 경로만 분석했어요.': 'Skeleton tool (ultralytics) not installed, so only the bar path was analyzed.',
  '영상을 열 수 없어요.': "Couldn't open the video.",
  '영상이 너무 짧아요.': 'The video is too short.',
  '🎉 신기록!': '🎉 New record!',
  '📈 예상 1RM 상승': '📈 Est. 1RM up',
  ' 예상 1RM ': ' est. 1RM ',

  // 알림 내용 일부
  ' 결제를 진행해 주세요.': ' Please proceed with payment.',
  ' 받은 프로그램과 내 기록은 계속 볼 수 있어요.':
      ' You can still view the programs you received and your logs.',
  ' 기록은 30일 동안 읽기 전용으로 볼 수 있어요.':
      ' Their logs stay viewable (read-only) for 30 days.',
  ' 사유: ': ' Reason: ',

  // 서버가 저장하는 종목 이름
  '벤치 프레스': 'Bench Press',
  '오버헤드 프레스': 'Overhead Press',
  '중량 풀업': 'Weighted Pull-up',
  '중량 딥스': 'Weighted Dip',
  '데드리프트': 'Deadlift',
  '스쿼트': 'Squat',
};

/// 이름 등이 들어가는 문장 ($1, $2 … 자리에 들어감)
final serverPatterns = <(RegExp, String)>[
  (RegExp(r'^원판을 놓친 구간 ([\d.]+)초는 손목 움직임으로 메웠어요\.'), r'Filled $1 s where the plate was lost using wrist motion.'),
  (RegExp(r'^자세 잡는 움직임 (\d+)개는 렙에서 뺐어요\.'), r'Excluded $1 setup movement(s) from the reps.'),
  (RegExp(r'^운동 영상 (\d+)개가 7일 뒤 정리돼요\. 기록·피드백·속도 분석 결과는 그대로 남아요\.'),
      r'$1 workout video(s) will be cleaned up in 7 days. Logs, feedback and speed analysis stay.'),
  (RegExp(r'^(.+?)님이 초대 코드로 코칭을 시작했어요\.'), r'$1 started coaching with your invite code.'),
  (RegExp(r'^(.+?)님이 다시 코칭을 신청했어요\.'), r'$1 applied for coaching again.'),
  (RegExp(r'^(.+?)님이 코칭을 신청했어요\.'), r'$1 applied for coaching.'),
  (RegExp(r'^(.+?) 코치가 신청을 수락했어요\.'), r'Coach $1 accepted your request.'),
  (RegExp(r'^(.+?) 코치가 신청을 거절했어요\.'), r'Coach $1 declined your request.'),
  (RegExp(r'^(.+?) 코치가 코칭을 종료했어요\.'), r'Coach $1 ended the coaching.'),
  (RegExp(r'^(.+?) 코치와의 코칭이 종료됐어요\.'), r'Coaching with coach $1 has ended.'),
  (RegExp(r'^(.+?)님이 신청을 취소했어요\.'), r'$1 canceled the request.'),
  (RegExp(r'^(.+?)님과의 코칭이 종료됐어요\.'), r'Coaching with $1 has ended.'),
  (RegExp(r'^(.+?) 코치가 "(.*)" 프로그램을 보냈어요\.'), r'Coach $1 sent you the program "$2".'),
  (RegExp(r'^(.+?) 코치가 "(.*)" 프로그램을 수정했어요\.'), r'Coach $1 updated the program "$2".'),
  (RegExp(r'^(.+?)님이 ([\d,]+)원을 결제했어요\.'), r'$1 paid ₩$2.'),
  (RegExp(r'^🎉 (.+)님 신기록$'), r'🎉 New record: $1'),
  (RegExp(r'^📈 (.+)님 예상 1RM 상승$'), r'📈 Est. 1RM up: $1'),
  (RegExp(r'^(.+?) 코치: '), r'Coach $1: '),
  (RegExp(r'^(.+?) 코치 · '), r'Coach $1 · '),
  (RegExp(r'^(.+?)님 · '), r'$1 · '),
  (RegExp(r' (\d+)세트$'), r' · Set $1'),
  (RegExp(r'\((.+)\)부터 다시 할 수 있어요\.'), r' (from $1).'),
  (RegExp(r'(\d+)회\)'), r'$1 reps)'),
  (RegExp(r'탄 (\d+)g'), r'C $1g'),
  (RegExp(r'단 (\d+)g'), r'P $1g'),
  (RegExp(r'지 (\d+)g'), r'F $1g'),
  (RegExp(r' · 운동$'), r' · Workout'),
];

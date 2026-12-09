import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 대화방 목록 한 줄
class ChatRoomInfo {
  ChatRoomInfo({
    required this.roomId,
    required this.otherId,
    required this.otherName,
    this.lastMessage = '',
    this.lastMessageAt,
    this.unread = 0,
  });

  final String roomId;
  final String otherId;
  final String otherName;
  final String lastMessage;
  final DateTime? lastMessageAt;
  final int unread;

  factory ChatRoomInfo.fromMap(Map<String, dynamic> m) => ChatRoomInfo(
        roomId: m['room_id'] as String,
        otherId: m['other_id'] as String,
        otherName: (m['other_name'] as String?) ?? '',
        lastMessage: (m['last_message'] as String?) ?? '',
        lastMessageAt: m['last_message_at'] == null
            ? null
            : DateTime.parse(m['last_message_at'] as String).toLocal(),
        unread: (m['unread'] as num?)?.toInt() ?? 0,
      );
}

/// 메시지 하나
class ChatMessage {
  ChatMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.mediaPath,
    this.mediaType,
  });

  final String id;
  final String roomId;
  final String senderId;
  final String body;
  final DateTime createdAt;

  /// 사진·영상 (없으면 null)
  final String? mediaPath;
  final String? mediaType; // 'image' / 'video'

  bool get isImage => mediaPath != null && mediaType == 'image';
  bool get isVideo => mediaPath != null && mediaType == 'video';

  factory ChatMessage.fromMap(Map<String, dynamic> m) => ChatMessage(
        id: m['id'] as String,
        roomId: m['room_id'] as String,
        senderId: m['sender_id'] as String,
        body: (m['body'] as String?) ?? '',
        createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
        mediaPath: m['media_path'] as String?,
        mediaType: m['media_type'] as String?,
      );
}

class ChatService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get myId => _db.auth.currentUser!.id;

  /// 내 대화방 목록 (최근 대화 순)
  static Future<List<ChatRoomInfo>> myRooms() async {
    final rows = await _db.rpc('my_chat_rooms') as List<dynamic>;
    return rows
        .map((r) => ChatRoomInfo.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// 상대와의 대화방 열기 (없으면 만듦)
  static Future<String> openRoom(String otherId) async {
    final id = await _db.rpc('get_or_create_room', params: {'p_other': otherId});
    return id as String;
  }

  /// 실시간 메시지 (오래된 → 최신)
  static Stream<List<ChatMessage>> messages(String roomId) {
    return _db
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('room_id', roomId)
        .order('created_at', ascending: true)
        .map((rows) => rows.map(ChatMessage.fromMap).toList());
  }

  static Future<void> send(String roomId, String body) async {
    await _db.from('messages').insert({
      'room_id': roomId,
      'sender_id': myId,
      'body': body.trim(),
    });
  }

  static const mediaBucket = 'chat-media';
  static const maxMediaBytes = 50 * 1024 * 1024;
  static final Map<String, (String, DateTime)> _urlCache = {};

  static String _mime(XFile f, bool video) {
    final mime = f.mimeType;
    if (mime != null && mime.startsWith(video ? 'video/' : 'image/')) return mime;
    final n = f.name.toLowerCase();
    if (video) {
      if (n.endsWith('.mov')) return 'video/quicktime';
      if (n.endsWith('.webm')) return 'video/webm';
      if (n.endsWith('.mkv')) return 'video/x-matroska';
      return 'video/mp4';
    }
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.webp')) return 'image/webp';
    if (n.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  static String _extOf(String mime) => switch (mime) {
        'video/quicktime' => 'mov',
        'video/webm' => 'webm',
        'video/x-matroska' => 'mkv',
        'image/png' => 'png',
        'image/webp' => 'webp',
        'image/gif' => 'gif',
        'image/jpeg' => 'jpg',
        _ => 'mp4',
      };

  /// 사진 고르기 (자동으로 줄여서 용량 절약)
  static Future<XFile?> pickImage({required bool camera}) => ImagePicker().pickImage(
        source: camera ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 80,
      );

  /// 영상 고르기 (촬영은 최대 60초)
  static Future<XFile?> pickVideo({required bool camera}) => ImagePicker().pickVideo(
        source: camera ? ImageSource.camera : ImageSource.gallery,
        maxDuration: const Duration(seconds: 60),
      );

  /// 사진·영상 보내기 (글은 같이 보내도 되고 비워도 돼요)
  static Future<void> sendMedia(String roomId, XFile file,
      {required bool video, String caption = ''}) async {
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes > maxMediaBytes) {
      throw Exception(tr('파일이 너무 커요 ({0}MB). 50MB 이하만 보낼 수 있어요.',
          [(bytes.lengthInBytes / 1024 / 1024).toStringAsFixed(1)]));
    }
    final mime = _mime(file, video);
    final path = '$roomId/$myId/${DateTime.now().millisecondsSinceEpoch}.${_extOf(mime)}';
    await Busy.run<void>(() async {
      await _db.storage.from(mediaBucket).uploadBinary(path, bytes,
          fileOptions: FileOptions(contentType: mime));
      try {
        await _db.from('messages').insert({
          'room_id': roomId,
          'sender_id': myId,
          'body': caption.trim(),
          'media_path': path,
          'media_type': video ? 'video' : 'image',
        });
      } catch (_) {
        // 메시지 저장 실패하면 올린 파일 정리
        await _db.storage.from(mediaBucket).remove([path]).catchError((_) => <FileObject>[]);
        rethrow;
      }
    }, video ? tr('영상 보내는 중…') : tr('사진 보내는 중…'));
  }

  /// 사진·영상 보기용 임시 주소 (50분 동안 재사용)
  static Future<String> mediaUrl(String path) async {
    final hit = _urlCache[path];
    if (hit != null && DateTime.now().isBefore(hit.$2)) return hit.$1;
    final url = await _db.storage.from(mediaBucket).createSignedUrl(path, 3600);
    _urlCache[path] = (url, DateTime.now().add(const Duration(minutes: 50)));
    return url;
  }

  /// 읽음 표시 (서버 시각 기준)
  static Future<void> markRead(String roomId) async {
    await _db.rpc('mark_room_read', params: {'p_room': roomId});
  }

  /// 내가 보낸 메시지 삭제 (사진·영상 파일도 같이)
  static Future<void> deleteMessage(String messageId, {String? mediaPath}) async {
    return Busy.run<void>(() async {
      await _db.from('messages').delete().eq('id', messageId);
      if (mediaPath != null) {
        try {
          await _db.storage.from(mediaBucket).remove([mediaPath]);
        } catch (_) {}
      }
    }, tr('삭제 중…'));
  }

  /// 대화방 숨기기 (새 메시지가 오면 다시 보여요)
  static Future<void> hideRoom(String roomId) async {
    return Busy.run<void>(() async {
      await _db.rpc('hide_room', params: {'p_room': roomId});
    }, tr('처리 중…'));
  }

  /// 받은 메시지도 '나에게서만' 삭제 (상대 화면은 그대로)
  static Future<void> hideMessage(String messageId) async {
    return Busy.run<void>(() async {
      await _db.from('message_hidden').insert({'message_id': messageId, 'user_id': myId});
    }, tr('삭제 중…'));
  }

  /// 대화 내용 전체 지우기 (나에게서만)
  static Future<void> clearRoom(String roomId) async {
    return Busy.run<void>(() async {
      await _db.rpc('clear_room', params: {'p_room': roomId});
    }, tr('지우는 중…'));
  }

  /// 이 방에서 내가 지운 것: (전체 지운 시각, 지운 메시지 id)
  static Future<(DateTime?, Set<String>)> roomState(String roomId) async {
    final rows = await _db.rpc('my_room_state', params: {'p_room': roomId}) as List<dynamic>;
    if (rows.isEmpty) return (null, <String>{});
    final r = Map<String, dynamic>.from(rows.first as Map);
    final cleared = r['cleared_at'] == null
        ? null
        : DateTime.parse(r['cleared_at'] as String).toLocal();
    final ids = ((r['hidden_ids'] as List?) ?? const []).map((e) => e as String).toSet();
    return (cleared, ids);
  }
}

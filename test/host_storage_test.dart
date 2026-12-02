import 'package:dsh_chat/services/host_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('不同 host 的 token 与 uid 严格分 key 隔离存储', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = HostAuthStorage();

    await storage.saveAuth(
      host: 'a.qingyu.im',
      uid: '10001',
      token: 'token_a',
    );
    await storage.saveAuth(
      host: 'b.qingyu.im',
      uid: '20002',
      token: 'token_b',
    );

    final authA = await storage.loadAuth('a.qingyu.im');
    final authB = await storage.loadAuth('b.qingyu.im');

    expect(authA?.uid, '10001');
    expect(authA?.token, 'token_a');
    expect(authB?.uid, '20002');
    expect(authB?.token, 'token_b');

    await storage.clearAuth('a.qingyu.im');
    expect(await storage.loadAuth('a.qingyu.im'), isNull);
    expect((await storage.loadAuth('b.qingyu.im'))?.token, 'token_b');
  });
}

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/attachments.dart';

void main() {
  testWidgets('camera and microphone each add only the actions they support', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    List<AttachSource> actions({required bool camera, required bool microphone}) =>
        attachmentSources(
          context,
          capture: (camera: camera, microphone: microphone),
        ).map((action) => action.value).toList();
    expect(actions(camera: false, microphone: false), [AttachSource.photo, AttachSource.file]);
    expect(actions(camera: true, microphone: false), [
      AttachSource.camera,
      AttachSource.photo,
      AttachSource.scan,
      AttachSource.file,
    ]);
    expect(actions(camera: false, microphone: true), [
      AttachSource.photo,
      AttachSource.record,
      AttachSource.file,
    ]);
  });
}

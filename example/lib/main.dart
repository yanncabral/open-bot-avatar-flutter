// Keep the demo runnable on Flutter 3.27, where Material is part of the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';

void main() => runApp(const MaterialApp(home: AvatarDemo()));

class AvatarDemo extends StatefulWidget {
  const AvatarDemo({super.key});

  @override
  State<AvatarDemo> createState() => _AvatarDemoState();
}

class _AvatarDemoState extends State<AvatarDemo> {
  final controller = AvatarController();
  AvatarMaterial material = AvatarMaterial.flat;
  AvatarDefinition definition = getAvatarExample('mug')!;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Open Bot Avatar')),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                OpenBotAvatar(
                  definition: definition,
                  size: 240,
                  controller: controller,
                  material: material,
                  color:
                      avatarGalleryColors[definition.id] ?? avatarDefaultColor,
                  followPointer: true,
                ),
                DropdownButton<AvatarDefinition>(
                  value: definition,
                  items: [
                    for (final avatar in [...avatarExamples, ...avatarGallery])
                      DropdownMenuItem(value: avatar, child: Text(avatar.name)),
                  ],
                  onChanged: (value) => setState(() => definition = value!),
                ),
                DropdownButton<AvatarMaterial>(
                  value: material,
                  items: [
                    for (final finish in AvatarMaterial.values)
                      DropdownMenuItem(value: finish, child: Text(finish.name)),
                  ],
                  onChanged: (value) => setState(() => material = value!),
                ),
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, child) => Column(
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final state in AvatarState.values)
                            ChoiceChip(
                              label: Text(state.name),
                              selected: controller.state == state,
                              onSelected: (_) => controller.state = state,
                            ),
                        ],
                      ),
                      SwitchListTile(
                        title: const Text('Happy'),
                        value: controller.mood == AvatarMood.happy,
                        onChanged: (happy) => controller.mood =
                            happy ? AvatarMood.happy : AvatarMood.neutral,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}

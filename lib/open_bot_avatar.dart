/// Interactive Open Bot Avatar rendering for Flutter.
library;

export 'src/avatar.dart';
export 'src/animator.dart'
    show
        AvatarAnimator,
        AvatarAnimationStep,
        avatarMoodProgress,
        avatarMoodTransitionDuration,
        settleAvatarMotionBlend;
export 'src/custom_material.dart';
export 'src/volume.dart' show AvatarVolume, EyePlane, VolumeAxis, VolumeSlice;
export 'src/definition.dart'
    show AvatarDefinition, AvatarEyes, AvatarValidation, validateAvatar;
export 'src/examples.dart';
export 'src/follow.dart';
export 'src/marks.dart'
    show
        AvatarMark,
        AvatarMarkShape,
        AvatarMarkDefinition,
        AvatarMarkPart,
        AvatarMarkContext;
export 'src/motion.dart'
    show
        AvatarMood,
        AvatarMotion,
        AvatarMotionBlend,
        AvatarState,
        AvatarBehavior,
        AvatarStateDefinition,
        AvatarPose,
        AvatarStateContext,
        AvatarView,
        avatarBaseYaw,
        avatarBasePitch,
        avatarDoneTurnSeconds,
        avatarDoneCycleSeconds,
        isAvatarState,
        isAvatarMood,
        resolveAvatarLook,
        computeAvatarPose;
export 'src/render_image.dart' show renderAvatarImage;
export 'src/srgb.dart' show avatarDefaultColor, avatarDefaultEyeColor;
export 'src/painter.dart'
    show
        AvatarAffineTransform,
        AvatarDrawCommand,
        AvatarEndLayer,
        AvatarLinearGradient,
        AvatarOpacityLayer,
        AvatarPathCommand,
        AvatarSceneEye,
        AvatarSceneFrame,
        AvatarVectorFrame,
        avatarDefaultDepth,
        avatarExtent,
        buildAvatarFrame,
        buildAvatarSceneFrame,
        renderAvatarScene,
        renderAvatarSvg;

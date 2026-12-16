import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../theme/nachna_theme.dart';
import '../utils/responsive_utils.dart';
import './mobile_input_screen.dart';

class OTPVerificationScreen extends StatefulWidget {
  final String mobileNumber;

  const OTPVerificationScreen({
    super.key,
    required this.mobileNumber,
  });

  @override
  State<OTPVerificationScreen> createState() => _OTPVerificationScreenState();
}

class _OTPVerificationScreenState extends State<OTPVerificationScreen>
    with TickerProviderStateMixin {
  final List<TextEditingController> _otpControllers = 
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _focusNodes = 
      List.generate(6, (_) => FocusNode());
  
  bool _isVerifying = false;
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;
  
  // Timer for resend OTP
  Timer? _resendTimer;
  int _resendCountdown = 30;
  bool _canResend = false;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    
    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOut,
    ));
    
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.1),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOutCubic,
    ));
    
    _animationController.forward();

    // Listen to focus changes so active digit box border updates cleanly
    for (final node in _focusNodes) {
      node.addListener(() {
        if (mounted) setState(() {});
      });
    }

    // Auto focus on first field
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNodes[0].requestFocus();
    });
    
    // Start resend timer
    _startResendTimer();
  }

  @override
  void dispose() {
    // Cancel timer first to prevent any callbacks during disposal
    _cancelResendTimer();
    // Dispose animation controller
    _animationController.dispose();
    // Dispose all text editing controllers
    for (var controller in _otpControllers) {
      controller.dispose();
    }
    // Dispose all focus nodes
    for (var node in _focusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  /// Safely cancel the resend timer
  void _cancelResendTimer() {
    _resendTimer?.cancel();
    _resendTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final screenHeight = screenSize.height;
    final screenWidth = screenSize.width;
    
    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: NachnaCanvas(
          child: SafeArea(
            child: AnimatedBuilder(
              animation: _animationController,
              builder: (context, child) {
                return FadeTransition(
                  opacity: _fadeAnimation,
                  child: SlideTransition(
                    position: _slideAnimation,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SingleChildScrollView(
                          physics: const ClampingScrollPhysics(),
                          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: constraints.maxHeight,
                            ),
                            child: Column(
                              children: [
                                SizedBox(height: ResponsiveUtils.spacingXXLarge(context)),
                                _buildHeader(screenHeight, screenWidth),
                                SizedBox(height: ResponsiveUtils.spacingXLarge(context)),
                                _buildOTPFields(screenHeight, screenWidth),
                                SizedBox(height: ResponsiveUtils.spacingLarge(context)),
                                _buildVerifyButton(screenHeight, screenWidth),
                                SizedBox(height: ResponsiveUtils.spacingMedium(context)),
                                _buildResendOption(screenHeight, screenWidth),
                                SizedBox(height: ResponsiveUtils.spacingMedium(context)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(double screenHeight, double screenWidth) {
    return Container(
      padding: ResponsiveUtils.paddingLarge(context),
      child: Column(
        children: [
          // Back Button
          Row(
            children: [
              Container(
                width: ResponsiveUtils.iconLarge(context),
                height: ResponsiveUtils.iconLarge(context),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(ResponsiveUtils.cardBorderRadius(context) * 0.6),
                  color: const Color(0xFFF2F0EB),
                  border: Border.all(
                    color: const Color(0x1F111113),
                    width: ResponsiveUtils.borderWidthThin(context),
                  ),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(ResponsiveUtils.cardBorderRadius(context) * 0.6),
                    onTap: () {
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (context) => const MobileInputScreen(),
                        ),
                      );
                    },
                    child: Icon(
                      Icons.arrow_back_ios_rounded,
                      color: const Color(0xFF121116),
                      size: ResponsiveUtils.iconSmall(context),
                    ),
                  ),
                ),
              ),
            ],
          ),
          
          SizedBox(height: ResponsiveUtils.spacingXLarge(context)),
          
          // Style 2 Nachna Brand Emblem
          Container(
            width: 82,
            height: 82,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: NachnaTheme.border),
              boxShadow: NachnaTheme.elevatedShadow,
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset('logo.png', fit: BoxFit.cover),
          ),
          
          SizedBox(height: ResponsiveUtils.spacingLarge(context)),
          
          // Title
          Text(
            'Enter OTP',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: ResponsiveUtils.h1(context),
              fontWeight: FontWeight.w800,
              color: const Color(0xFF121116),
              letterSpacing: -0.5,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          
          SizedBox(height: ResponsiveUtils.spacingMedium(context)),
          
          // Subtitle
          RichText(
            textAlign: TextAlign.center,
            text: TextSpan(
              style: TextStyle(
                fontSize: ResponsiveUtils.body2(context),
                color: const Color(0xFF52505C),
              ),
              children: [
                const TextSpan(text: 'We sent a 6-digit code to\n'),
                TextSpan(
                  text: '+91 ${widget.mobileNumber}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFE11D48),
                    fontSize: ResponsiveUtils.body1(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOTPFields(double screenHeight, double screenWidth) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: (screenWidth * 0.05).clamp(16.0, 24.0),
        vertical: 12,
      ),
      child: AutofillGroup(
        child: Row(
          children: List.generate(6, (index) {
            return Expanded(
              child: Container(
                height: ResponsiveUtils.buttonHeight(context).clamp(50.0, 60.0),
                margin: EdgeInsets.only(
                  left: index == 0 ? 0 : 4,
                  right: index == 5 ? 0 : 4,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: NachnaTheme.surface,
                  border: Border.all(
                    color: _focusNodes[index].hasFocus
                        ? NachnaTheme.accent
                        : NachnaTheme.borderStrong,
                    width: _focusNodes[index].hasFocus ? 2 : 1,
                  ),
                  boxShadow: NachnaTheme.softShadow,
                ),
                child: Center(
                  child: TextFormField(
                    controller: _otpControllers[index],
                    focusNode: _focusNodes[index],
                    keyboardType: TextInputType.number,
                    autofillHints: index == 0 ? [AutofillHints.oneTimeCode] : null,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      // Allow longer input for auto-fill on first field, limit others to 1
                      if (index != 0) LengthLimitingTextInputFormatter(1),
                    ],
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: NachnaTheme.ink,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                    decoration: const InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                    onChanged: (value) {
                      setState(() {});
                      if (value.isNotEmpty) {
                        // Check if this is a paste operation or auto-fill (more than 1 digit)
                        if (value.length > 1) {
                          _handleAutoFillOTP(value, index);
                          return;
                        }
                        
                        // Single digit input - move to next field
                        if (index < 5) {
                          _focusNodes[index + 1].requestFocus();
                        } else {
                          // Last field, dismiss keyboard and auto-verify
                          FocusScope.of(context).unfocus();
                          _autoVerifyIfComplete();
                        }
                      } else if (index > 0) {
                        _focusNodes[index - 1].requestFocus();
                      }
                    },
                    onTap: () {
                      // Clear current field when tapped for manual input
                      _otpControllers[index].clear();
                      // Also clear any extra characters in first field from auto-fill
                      if (index == 0 && _otpControllers[0].text.length > 1) {
                        _otpControllers[0].clear();
                      }
                      setState(() {});
                    },
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _buildVerifyButton(double screenHeight, double screenWidth) {
    return Container(
      margin: ResponsiveUtils.paddingLarge(context),
      child: Consumer<AuthProvider>(
        builder: (context, authProvider, child) {
          final isLoading = _isVerifying || authProvider.isLoading;
          final isComplete = _otpControllers.every((controller) => controller.text.isNotEmpty);
          final isDisabled = !isComplete || isLoading;
          
          return Container(
            width: double.infinity,
            height: ResponsiveUtils.buttonHeight(context),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: isDisabled ? const Color(0xFFE9E6DF) : NachnaTheme.ink,
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: isDisabled ? null : _verifyOTP,
                child: Container(
                  alignment: Alignment.center,
                  child: isLoading
                      ? SizedBox(
                          width: ResponsiveUtils.iconMedium(context),
                          height: ResponsiveUtils.iconMedium(context),
                          child: const CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : Text(
                          'Verify & Continue',
                          style: TextStyle(
                            color: isDisabled ? NachnaTheme.ink3 : Colors.white,
                            fontSize: ResponsiveUtils.body1(context),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildResendOption(double screenHeight, double screenWidth) {
    return Container(
      padding: ResponsiveUtils.paddingLarge(context),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: ResponsiveUtils.spacingXSmall(context),
        children: [
          Text(
            "Didn't receive the code?",
            style: TextStyle(
              fontSize: ResponsiveUtils.body2(context),
              color: const Color(0xFF52505C),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          GestureDetector(
            onTap: _canResend ? _resendOTP : null,
            child: Text(
              _canResend ? 'Resend' : 'Resend in ${_resendCountdown}s',
              style: TextStyle(
                fontSize: ResponsiveUtils.body2(context),
                color: _canResend 
                    ? const Color(0xFFE11D48) 
                    : const Color(0xFF83808E),
                fontWeight: FontWeight.w600,
                decoration: _canResend 
                    ? TextDecoration.underline 
                    : TextDecoration.none,
                decorationColor: const Color(0xFFE11D48),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  void _verifyOTP() async {
    if (_isVerifying) return; // Prevent multiple calls
    
    final otp = _otpControllers.map((controller) => controller.text).join();
    
    if (otp.length != 6) {
      _showErrorMessage('Please enter complete 6-digit OTP');
      return;
    }

    // Dismiss keyboard
    FocusScope.of(context).unfocus();

    setState(() {
      _isVerifying = true;
    });

    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final success = await authProvider.verifyOTPAndLogin(
        mobileNumber: widget.mobileNumber,
        otp: otp,
      );
      
      if (mounted) {
        setState(() {
          _isVerifying = false;
        });

        if (success) {
          // Don't manually navigate - let AuthWrapper handle it automatically
          // The AuthProvider state will change to 'authenticated' or 'profileIncomplete'
          // and AuthWrapper will detect this change and navigate appropriately
          print('[OTP Verification] Login successful - AuthWrapper will handle navigation');
          
          // Just pop back to let the AuthWrapper take over
          Navigator.of(context).pushNamedAndRemoveUntil(
            '/', // Go to root route which is handled by AuthWrapper
            (route) => false,
          );
        } else {
          _showErrorMessage(authProvider.errorMessage ?? 'OTP verification failed');
          _clearOTPFields();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isVerifying = false;
        });
        _showErrorMessage('Verification failed. Please try again.');
        _clearOTPFields();
      }
    }
  }

  void _resendOTP() async {
    if (!_canResend) return;
    
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final success = await authProvider.sendOTP(mobileNumber: widget.mobileNumber);
    
    if (mounted) {
      if (success) {
        _showSuccessMessage('OTP sent successfully');
        _clearOTPFields();
        _focusNodes[0].requestFocus();
        
        // Restart the timer
        _startResendTimer();
      } else {
        _showErrorMessage(authProvider.errorMessage ?? 'Failed to resend OTP');
      }
    }
  }

  void _clearOTPFields() {
    for (var controller in _otpControllers) {
      controller.clear();
    }
  }

  void _showErrorMessage(String message) {
    if (!mounted) return;
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(color: Colors.white),
        ),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  void _showSuccessMessage(String message) {
    if (!mounted) return;
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(color: Colors.white),
        ),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  void _handleAutoFillOTP(String inputText, int currentIndex) {
    // Extract only digits from input text
    final digits = inputText.replaceAll(RegExp(r'[^0-9]'), '');
    
    print('[OTP AutoFill] Received: "$inputText", Digits: "$digits", Length: ${digits.length}, Current Index: $currentIndex');
    
    if (digits.length >= 6) {
      // Clear all fields first
      for (var controller in _otpControllers) {
        controller.clear();
      }
      
      // Fill all 6 OTP fields with the digits
      for (int i = 0; i < 6; i++) {
        _otpControllers[i].text = digits[i];
      }
      
      print('[OTP AutoFill] Filled all fields with: ${digits.substring(0, 6)}');
      
      // Dismiss keyboard and auto-verify after a short delay
      FocusScope.of(context).unfocus();
      
      // Auto-verify with a slight delay to ensure UI updates
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) {
          print('[OTP AutoFill] Auto-verifying OTP');
          _autoVerifyIfComplete();
        }
      });
    } else if (digits.length > 1) {
      // Handle partial digits (less than 6)
      // Clear all fields first
      for (var controller in _otpControllers) {
        controller.clear();
      }
      
      // Fill as many fields as we have digits
      for (int i = 0; i < digits.length && i < 6; i++) {
        _otpControllers[i].text = digits[i];
      }
      
      // Focus on the next empty field if available
      final nextIndex = digits.length < 6 ? digits.length : 5;
      if (nextIndex < 6) {
        _focusNodes[nextIndex].requestFocus();
      }
    } else {
      // Single digit - just set it in the current field and move to next
      _otpControllers[currentIndex].text = digits.isNotEmpty ? digits[0] : '';
      if (currentIndex < 5 && digits.isNotEmpty) {
        _focusNodes[currentIndex + 1].requestFocus();
      }
    }
  }

  void _autoVerifyIfComplete() {
    final otp = _otpControllers.map((controller) => controller.text).join();
    final isComplete = otp.length == 6;
    
    print('[OTP AutoVerify] Current OTP: "$otp", Length: ${otp.length}, Is Complete: $isComplete, Is Verifying: $_isVerifying');
    
    if (isComplete && !_isVerifying) {
      print('[OTP AutoVerify] Starting auto-verification...');
      // Add a small delay to ensure UI updates
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted && !_isVerifying) {
          print('[OTP AutoVerify] Calling _verifyOTP()');
          _verifyOTP();
        }
      });
    }
  }

  void _startResendTimer() {
    // Cancel any existing timer using the safe helper
    _cancelResendTimer();

    // Reset countdown and disable resend
    if (mounted) {
      setState(() {
        _resendCountdown = 30;
        _canResend = false;
      });
    }

    // Start new timer
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _resendCountdown--;
        });

        if (_resendCountdown <= 0) {
          setState(() {
            _canResend = true;
          });
          timer.cancel();
          _resendTimer = null;
        }
      } else {
        timer.cancel();
        _resendTimer = null;
      }
    });
  }

  // Additional method to handle keyboard suggestions and auto-fill
  void _handleKeyboardSuggestion(String suggestion) {
    print('[OTP Suggestion] Received suggestion: "$suggestion"');
    if (suggestion.length >= 6) {
      _handleAutoFillOTP(suggestion, 0);
    }
  }
} 
package com.konkan.cardroom

import android.app.Activity
import android.app.AlertDialog
import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.AnimatorSet
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.*
import android.content.SharedPreferences
import android.content.Context
import android.content.Intent
import android.content.ActivityNotFoundException
import android.net.Uri
import android.content.res.ColorStateList
import android.os.Handler
import android.os.Looper
import android.widget.SeekBar
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.view.animation.PathInterpolator
import android.widget.ArrayAdapter
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView
import android.widget.PopupMenu
import com.konkan.cardroom.core.MatchConfiguration
import com.konkan.cardroom.core.MatchMode
import com.konkan.cardroom.core.MatchTeams
import com.konkan.cardroom.core.Difficulty
import com.konkan.cardroom.core.TurnPhase
import com.konkan.cardroom.core.Card
import com.konkan.cardroom.core.Rank
import com.konkan.cardroom.core.Suit
import kotlin.math.*

/** Native activity shell: the table is retained underneath menus, so Continue keeps the match. */
class MainActivity : Activity() {
    private lateinit var controller: GameController
    private lateinit var table: CanvasGameView
    private lateinit var room: FrameLayout
    private var menu: View? = null
    private var showingSetup = false
    private var sheet: View? = null
    private var gameplayPopup: PopupMenu? = null
    private var gameplayAnchor: View? = null
    private var sheetScroll: ScrollView? = null
    private var sheetSurface: View? = null
    private var sheetScrim: ColorDrawable? = null
    private var sheetIsGuide = false
    private var sheetAnimation: AnimatorSet? = null
    private var sheetTransition = 0
    private var sheetClosing = false
    private val ui = Handler(Looper.getMainLooper())
    private var splashShowing = false
    private var menuShowing = true
    private var matchStarted = false
    private var settingsShowing = false
    private var helpShowing = false
    private var aboutShowing = false
    private var pointsShowing = false
    private var activityResumed = false
    private var bottomInsetPx = 0
    private var topInsetPx = 0
    private var windowPolicyInstalled=false
    private data class BarAppearance(val status:Int,val navigation:Int,val lightNavigation:Boolean,val hideNavigation:Boolean)
    private var lastBarAppearance:BarAppearance?=null
    private val settingsRefreshers=mutableListOf<()->Unit>()
    private var menuNeedsRefresh=false
    private var guidePainter: CardPainter? = null
    private val guideCardViews = mutableListOf<View>()
    private val preferences by lazy { getSharedPreferences("konkan_android_settings", MODE_PRIVATE) }
    private val faceKeys = listOf("classic", "illustratedClassic", "kurdish", "arab", "football", "celebrities")
    private val faceNames = listOf("Classic", "Illustrated Classic", "Kurdish", "Arab", "Football", "Celebrities")
    private val backKeys = listOf("classic", "emerald", "onyx", "royal", "madridBarcelona", "duhokZakho")
    private val backNames = listOf("Classic red & blue", "Emerald & gold", "Onyx & silver", "Royal purple & teal", "Real Madrid & Barcelona", "Zakho & Duhok")
    private val levels = listOf(Difficulty.EASY, Difficulty.HARD, Difficulty.VERY_HARD)
    private val levelNames = listOf("Easy", "Hard", "Very hard")
    private val durations = listOf(15, 30, 60)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applySavedOrientation()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        loadTheme()
        AndroidSound.prepare(this)
        controller = GameController()
        table = CanvasGameView(this, controller).apply {
            onMenu = { showGameplayMenu() }
            onSettings = { showSettings() }
            onHelp = { showRules() }
            // The same in-table result panel as iOS is rendered by CanvasGameView.
            onResult = { immersive() }
        }
        applyArtwork()
        room = FrameLayout(this).apply {
            background = roomBackground()
            addView(table, FrameLayout.LayoutParams(-1, -1))
            setOnApplyWindowInsetsListener { view, insets ->
                val cutout = if (Build.VERSION.SDK_INT >= 28) insets.displayCutout?.let {
                    intArrayOf(it.safeInsetLeft, it.safeInsetTop, it.safeInsetRight, it.safeInsetBottom)
                } ?: IntArray(4) else IntArray(4)
                if(Build.VERSION.SDK_INT>=28) {
                    val windowBounds=if(Build.VERSION.SDK_INT>=30)windowManager.currentWindowMetrics.bounds else null
                    val screenWidth=windowBounds?.width() ?: window.decorView.width.takeIf { it>0 } ?: resources.displayMetrics.widthPixels
                    val screenHeight=windowBounds?.height() ?: window.decorView.height.takeIf { it>0 } ?: resources.displayMetrics.heightPixels
                    // Edge-to-edge modes can report zero safe insets around a punch hole.
                    // Its physical rectangle still identifies the nearest unsafe edge.
                    insets.displayCutout?.boundingRects?.forEach { bounds ->
                        if(!bounds.isEmpty && bounds.right>0 && bounds.bottom>0 && bounds.left<screenWidth && bounds.top<screenHeight) {
                            val distances=intArrayOf(bounds.left,bounds.top,screenWidth-bounds.right,screenHeight-bounds.bottom)
                            val edge=distances.indices.minBy { distances[it] }
                            val depth=when(edge){0->bounds.right;1->bounds.bottom;2->screenWidth-bounds.left;else->screenHeight-bounds.top}
                            cutout[edge]=max(cutout[edge],depth.coerceAtLeast(0))
                        }
                    }
                }
                val hideNavigation=hideNavigationForGame()
                val safe = if (Build.VERSION.SDK_INT >= 30) {
                    val types = WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
                    val stableTypes=if(hideNavigation)WindowInsets.Type.statusBars() or WindowInsets.Type.displayCutout() else types
                    val bars = insets.getInsetsIgnoringVisibility(stableTypes)
                    val visible = insets.getInsets(types)
                    intArrayOf(max(max(bars.left,visible.left),cutout[0]),max(max(bars.top,visible.top),cutout[1]),
                        max(max(bars.right,visible.right),cutout[2]),max(max(bars.bottom,visible.bottom),cutout[3]))
                } else {
                    @Suppress("DEPRECATION")
                    intArrayOf(max(max(insets.systemWindowInsetLeft,if(hideNavigation)0 else insets.stableInsetLeft),cutout[0]),
                        max(max(insets.systemWindowInsetTop,insets.stableInsetTop),cutout[1]),
                        max(max(insets.systemWindowInsetRight,if(hideNavigation)0 else insets.stableInsetRight),cutout[2]),
                        max(max(insets.systemWindowInsetBottom,if(hideNavigation)0 else insets.stableInsetBottom),cutout[3]))
                }
                val left=safe[0];val top=safe[1];val right=safe[2];val bottom=safe[3]
                val changed=bottomInsetPx!=bottom || topInsetPx!=top || view.paddingLeft!=left || view.paddingRight!=right
                bottomInsetPx=bottom;topInsetPx=top
                if(changed)view.setPadding(left,top,right,0)
                // Geometry stays above the safe edge; the full card bitmap can paint below it.
                table.bottomSafeInset = bottom / resources.displayMetrics.density
                updateSafeBottomMargin(menu); updateSafeBottomMargin(sheet)
                if(changed){layoutSheetSurface();view.invalidate()}
                insets
            }
        }
        setContentView(room)
        room.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) layoutSheetSurface()
        }
        installWindowPolicy()
        showSplash()
    }

    /** PhoneWindow's controller requires DecorView; install policy only after setContentView. */
    @Suppress("DEPRECATION")
    private fun installWindowPolicy(){
        if(windowPolicyInstalled)return
        val decor=window.decorView
        if(Build.VERSION.SDK_INT>=30){
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.apply{
                show(WindowInsets.Type.systemBars())
                systemBarsBehavior=WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        }else{
            decor.systemUiVisibility=View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
        if(Build.VERSION.SDK_INT>=28){
            val attributes=window.attributes
            if(attributes.layoutInDisplayCutoutMode!=WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES){
                attributes.layoutInDisplayCutoutMode=WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                window.attributes=attributes
            }
        }
        windowPolicyInstalled=true
        immersive()
    }

    @Suppress("DEPRECATION")
    private fun immersive() {
        // applyArtwork and focus callbacks can run before the content/decor has been installed.
        if(!windowPolicyInstalled)return
        val overlayActive=menuShowing || splashShowing || settingsShowing || helpShowing || aboutShowing || pointsShowing || gameplayPopup!=null
        // A paused table remains stable behind the moving scrim; hiding it mid-transition flashes felt.
        val visibility=if(menuShowing || splashShowing)View.INVISIBLE else View.VISIBLE
        if(::table.isInitialized && table.visibility!=visibility)table.visibility=visibility
        if(::room.isInitialized)room.invalidate()
        val handVisible=matchStarted && !overlayActive && ::controller.isInitialized && !controller.showsResult && !controller.isEliminated
        val hideNavigation=hideNavigationForGame()
        val appearance=BarAppearance(AndroidTheme.toolbarColor,if(Build.VERSION.SDK_INT==26)PANEL else Color.TRANSPARENT,handVisible,hideNavigation)
        if(appearance==lastBarAppearance)return
        lastBarAppearance=appearance
        window.statusBarColor=appearance.status
        window.navigationBarColor=appearance.navigation
        if(Build.VERSION.SDK_INT>=30){
            window.insetsController?.apply {
                show(WindowInsets.Type.statusBars())
                if(hideNavigation)hide(WindowInsets.Type.navigationBars()) else show(WindowInsets.Type.navigationBars())
                systemBarsBehavior=WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
            window.insetsController?.setSystemBarsAppearance(
                if(handVisible)WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS else 0,
                WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS)
        }else{
            var flags=View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            if(hideNavigation)flags=flags or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            if(Build.VERSION.SDK_INT>=27 && handVisible)flags=flags or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            if(window.decorView.systemUiVisibility!=flags)window.decorView.systemUiVisibility=flags
        }
        if(::room.isInitialized)room.requestApplyInsets()
    }

    private fun hideNavigationForGame()=matchStarted && !menuShowing && !splashShowing && !settingsShowing && !helpShowing && !aboutShowing && !pointsShowing && gameplayPopup==null

    private fun roomBackground()=RoomFeltDrawable(resources.displayMetrics.density,toolbarInset={topInsetPx})

    private fun safeOverlayParams()=FrameLayout.LayoutParams(-1,-1).apply{bottomMargin=bottomInsetPx}
    private fun updateSafeBottomMargin(overlay:View?){
        val params=overlay?.layoutParams as? FrameLayout.LayoutParams ?: return
        if(params.bottomMargin!=bottomInsetPx){params.bottomMargin=bottomInsetPx;overlay.layoutParams=params}
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) { super.onWindowFocusChanged(hasFocus); if (hasFocus) immersive() }
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        closeGameplayMenu()
        if (!::room.isInitialized) return
        if (menuShowing && !splashShowing) {
            if (sheet == null) showMainMenu() else menuNeedsRefresh = true
        }
        layoutSheetSurface()
        room.requestApplyInsets()
    }
    override fun onResume() {
        super.onResume()
        activityResumed = true
        if (::controller.isInitialized) resumeTableIfActive()
    }
    override fun onPause() { activityResumed = false; closeGameplayMenu(resume=false); if (::controller.isInitialized) controller.pause(); super.onPause() }
    override fun onDestroy() {
        closeGameplayMenu(resume=false)
        cancelSheetAnimation()
        ui.removeCallbacksAndMessages(null)
        guidePainter?.dispose(); guidePainter = null; guideCardViews.clear()
        AndroidSound.release()
        if (::table.isInitialized) table.release()
        if (::controller.isInitialized) controller.dispose()
        super.onDestroy()
    }
    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onBackPressed() { when { gameplayPopup!=null -> closeGameplayMenu(); sheet != null -> closeSheet(); showingSetup -> { showingSetup = false; showMainMenu() }; splashShowing -> finishSplash(); !menuShowing && matchStarted -> showMainMenu(); else -> super.onBackPressed() } }

    private fun showGameplayMenu() {
        if(gameplayPopup!=null || menuShowing || splashShowing || sheet!=null || isFinishing || isDestroyed)return
        val bounds=table.gameplayMenuBounds()
        val anchor=View(this).apply { importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO }
        val popup=PopupMenu(this,anchor,Gravity.END)
        popup.menu.add(0,1,0,"Main menu")
        popup.menu.add(0,5,1,"Show points")
        popup.menu.add(0,2,2,"How to play")
        popup.menu.add(0,3,3,"Settings")
        popup.menu.add(0,4,4,"About Konkan")
        popup.setOnMenuItemClickListener { item ->
            tapSound()
            when(item.itemId){1->showMainMenu();2->showRules();3->showSettings();4->showAbout();5->showPoints()}
            true
        }
        popup.setOnDismissListener { if(gameplayPopup===popup)closeGameplayMenu() }
        gameplayPopup=popup;gameplayAnchor=anchor;controller.pause()
        room.addView(anchor,FrameLayout.LayoutParams(dp(bounds.width()),dp(bounds.height()),Gravity.TOP or Gravity.RIGHT).apply {
            rightMargin=(table.width-bounds.right*resources.displayMetrics.density).roundToInt().coerceAtLeast(0)
            topMargin=dp(bounds.top)
        })
        immersive()
        anchor.post {
            if(gameplayPopup===popup && activityResumed && !isFinishing && !isDestroyed && anchor.isAttachedToWindow)popup.show()
            else if(gameplayPopup===popup)closeGameplayMenu()
        }
    }
    private fun closeGameplayMenu(resume:Boolean=true) {
        val popup=gameplayPopup ?: return
        gameplayPopup=null
        gameplayAnchor?.let { if(::room.isInitialized)room.removeView(it) };gameplayAnchor=null
        popup.setOnDismissListener(null);popup.dismiss()
        immersive()
        if(resume && ::controller.isInitialized)resumeTableIfActive()
    }

    private fun showSplash() {
        splashShowing = true; menuShowing = true; controller.pause()
        val overlay = FrameLayout(this).apply { background = RoomFeltDrawable(resources.displayMetrics.density, true) }
        overlay.addView(MenuHeroView(this, preferences, 0f, 0f, splash = true), FrameLayout.LayoutParams(-1, -1))
        overlay.setOnClickListener { finishSplash() }
        room.addView(overlay, safeOverlayParams()); menu = overlay
        immersive()
        val animated=ValueAnimator.areAnimatorsEnabled()
        ui.postDelayed({ if(splashShowing && activityResumed)AndroidSound.play(if(animated)"shuffleRiffle" else "yourTurn") },60)
        if(animated)ui.postDelayed({ if(splashShowing && activityResumed)AndroidSound.play("yourTurn") },800)
        ui.postDelayed({ finishSplash() }, if(animated)2400 else 800)
    }
    private fun finishSplash() {
        if (!splashShowing) return
        splashShowing = false; showMainMenu()
    }

    private fun showMainMenu() {
        if (!::room.isInitialized || isFinishing || isDestroyed) return
        controller.pause(); menuShowing = true
        menu?.let { room.removeView(it) }
        val width = resources.configuration.screenWidthDp.toFloat()
        val height = resources.configuration.screenHeightDp.toFloat()
        val wide = width >= 640 && width > height * 1.15f
        val short = height < 520
        val fold = showingSetup && !wide && height < 900
        val tight = showingSetup && !wide && height < 700
        val overlay = FrameLayout(this).apply { background = RoomFeltDrawable(resources.displayMetrics.density, true) }
        val scroll = ScrollView(this).apply { isFillViewport = true; clipToPadding = false; isVerticalScrollBarEnabled = false }
        val page = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
            val gutter = if (wide) if(width >= 900) 40 else 24 else 20
            setPadding(dp(gutter), dp(if (tight) 12 else if(fold)16 else if(wide && short)16 else 28), dp(gutter), dp(if(tight)12 else 28))
        }
        val panel = if (showingSetup) setupPanel(tight) else menuButtons(short)
        if (wide) {
            val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
            val cardW = min(92f,max(50f,height*.1f));val title = min(60f,max(34f,height*.066f))
            row.addView(MenuHeroView(this,preferences,cardW,title),LinearLayout.LayoutParams(0,dp(heroHeight(cardW,title)),1f))
            val panelWidth = min(400f,(width-(if(width>=900)80 else 48))* .56f)
            row.addView(panel,LinearLayout.LayoutParams(dp(panelWidth),-2).apply { leftMargin=dp(if(width>=900)56 else 28) })
            page.addView(row,LinearLayout.LayoutParams(min(dp(width-48),dp(960)),-2))
        } else {
            if (!tight) {
                if(fold) page.addView(compactHero(),spaced(-1,dp(40),0))
                else {
                    val cardW=min(if(width>=700)96f else 80f,max(46f,width*.15f))
                    val title=min(if(width>=700)64f else 54f,max(34f,width*.105f))
                    page.addView(MenuHeroView(this,preferences,cardW,title),LinearLayout.LayoutParams(-1,dp(heroHeight(cardW,title))))
                }
            }
            page.addView(panel,spaced(dp(min(if(width>=700)460f else 440f,width-40)),-2,if(tight)0 else if(fold)18 else 26))
        }
        if(!tight)page.addView(label("IRAQI KONKAN  ·  106 CARDS  ·  OPEN WITH 51",9f,AndroidTheme.alpha(DIM,.85f)).apply {
            typeface=AndroidTheme.mono;letterSpacing=.22f;gravity=Gravity.CENTER;setSingleLine(false)
        },spaced(-1,-2,26))
        scroll.addView(page,FrameLayout.LayoutParams(-1,-1));overlay.addView(scroll,FrameLayout.LayoutParams(-1,-1))
        room.addView(overlay,safeOverlayParams());menu=overlay
        table.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        if(sheet!=null){overlay.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS;sheet?.bringToFront()}
        immersive()
    }
    private fun heroHeight(cardWidth:Float,title:Float)=cardWidth*2.08f+title*1.36f+max(9.5f,title*.19f)*1.2f
    private fun compactHero():View = LinearLayout(this).apply {
        orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER
        addView(SealView(this@MainActivity),LinearLayout.LayoutParams(dp(38),dp(38)))
        addView(LinearLayout(this@MainActivity).apply {
            orientation=LinearLayout.VERTICAL
            addView(label("KONKAN",24f,CREAM,true).apply { letterSpacing=.21f })
            addView(label("THE IRAQI CARD ROOM",8f,GOLD).apply { letterSpacing=.32f },spaced(-1,-2,3))
        },LinearLayout.LayoutParams(-2,-2).apply {leftMargin=dp(12)})
    }
    private fun menuButtons(short:Boolean):View=LinearLayout(this).apply {
        orientation=LinearLayout.VERTICAL
        if(matchStarted)addView(menuRow("Continue","Back to your table","play",true,short) {
            leaveMenu()
        },spaced(-1,-2,0))
        addView(menuRow("New game","Choose the players, level and timer","spade",!matchStarted,short) {
            showingSetup=true;showMainMenu()
        },spaced(-1,-2,if(matchStarted)if(short)9 else 12 else 0))
        addView(menuRow("How to play","The rules, with examples","book",false,short) {showRules()},spaced(-1,-2,if(short)9 else 12))
        addView(menuRow("Settings","Table, cards, sound and more","sliders",false,short) {showSettings()},spaced(-1,-2,if(short)9 else 12))
        addView(menuRow("About Konkan","The game and its developer","person",false,short) {showAbout()},spaced(-1,-2,if(short)9 else 12))
    }
    private fun menuRow(title:String,caption:String,icon:String,prominent:Boolean=false,short:Boolean=false,action:()->Unit):View {
        val row=LinearLayout(this).apply {
            orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;minimumHeight=dp(if(short)52 else 64)
            setPadding(dp(16),dp(10),dp(16),dp(10));isClickable=true;isFocusable=true;contentDescription="$title. $caption"
            background=if(prominent)GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,intArrayOf(blend(GOLD,Color.WHITE,.24f),GOLD,GOLD)).apply {cornerRadius=dp(16).toFloat();setStroke(dp(1),AndroidTheme.alpha(Color.WHITE,.25f))}
            else rounded(AndroidTheme.alpha(Color.BLACK,.18f),AndroidTheme.alpha(GOLD,.22f),16f)
            setOnClickListener { tapSound();action() }
        }
        val fg=if(prominent)AndroidTheme.palette.panel else CREAM
        row.addView(GlyphView(this,icon,if(prominent)AndroidTheme.palette.panel else GOLD,16f).apply {
            background=rounded(AndroidTheme.alpha(if(prominent)AndroidTheme.palette.panel else GOLD,.12f),Color.TRANSPARENT,40f)
        },LinearLayout.LayoutParams(dp(38),dp(38)))
        row.addView(LinearLayout(this).apply {
            orientation=LinearLayout.VERTICAL
            addView(label(title,19f,fg,true).apply {typeface=Typeface.create("serif",Typeface.BOLD)})
            addView(label(caption,11.5f,if(prominent)AndroidTheme.alpha(AndroidTheme.palette.panel,.72f) else DIM),spaced(-1,-2,2))
        },LinearLayout.LayoutParams(0,-2,1f).apply {leftMargin=dp(14);rightMargin=dp(6)})
        row.addView(GlyphView(this,"chevron",AndroidTheme.alpha(fg,.55f),12f),LinearLayout.LayoutParams(dp(12),dp(18)))
        return row
    }

    private fun setupPanel(compact:Boolean):View=LinearLayout(this).apply {
        orientation=LinearLayout.VERTICAL;val inset=if(compact)16 else 18;setPadding(dp(inset),dp(inset),dp(inset),dp(inset))
        background=rounded(AndroidTheme.alpha(Color.BLACK,.2f),AndroidTheme.alpha(GOLD,.18f),22f)
        val gap=if(compact)13 else 16
        val header=LinearLayout(this@MainActivity).apply {orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL}
        header.addView(GlyphView(this@MainActivity,"back",GOLD,14f).apply {
            background=rounded(AndroidTheme.alpha(Color.WHITE,.07f),AndroidTheme.alpha(GOLD,.28f),36f)
            contentDescription="Back";setOnClickListener {showingSetup=false;showMainMenu()}
        },LinearLayout.LayoutParams(dp(36),dp(36)))
        header.addView(LinearLayout(this@MainActivity).apply {orientation=LinearLayout.VERTICAL
            addView(label("New game",22f,CREAM,true));addView(label("Choose the table, level and timer",11.5f,DIM),spaced(-1,-2,2))
        },LinearLayout.LayoutParams(0,-2,1f).apply {leftMargin=dp(12)})
        addView(header)
        addView(matchSetupControls { showMainMenu() }, spaced(-1, -2, gap))
        addView(sectionHeader("PLAYERS",false),spaced(-1,-2,gap))
        val playerRow=LinearLayout(this@MainActivity).apply {orientation=LinearLayout.HORIZONTAL;isBaselineAligned=false}
        for(count in 2..4){
            val selected=savedPlayerCount()==count
            val tile=LinearLayout(this@MainActivity).apply {orientation=LinearLayout.VERTICAL;gravity=Gravity.CENTER;setPadding(dp(6),dp(11),dp(6),dp(11));background=choiceBackground(selected,14f)
                addView(SeatDiagramView(this@MainActivity,count,selected),LinearLayout.LayoutParams(dp(if(compact)62 else 62),dp(62)))
                addView(label("$count players",13f,CREAM).apply {gravity=Gravity.CENTER;typeface=AndroidTheme.medium},spaced(-1,-2,7))
                addView(label(listOf("Narin","Dara","Roj").take(count-1).joinToString(" · "),10f,if(selected)GOLD else DIM).apply {gravity=Gravity.CENTER;maxLines=1},spaced(-1,-2,7))
                contentDescription="$count players";setOnClickListener {
                    preferences.edit().putInt("players",count).apply { if(count!=4)putString("matchTeams",MatchTeams.INDIVIDUALS.name) }.apply()
                    showMainMenu()
                }
            }
            playerRow.addView(tile,LinearLayout.LayoutParams(0,-2,1f).apply {if(count>2)leftMargin=dp(10)})
        }
        addView(playerRow,spaced(-1,-2,10));addView(sectionHeader("LEVEL",false),spaced(-1,-2,gap))
        levels.forEachIndexed {index,level->addView(levelRow(index,level==savedDifficulty()){preferences.edit().putString("difficulty",level.name).apply();showMainMenu()},spaced(-1,-2,if(index==0)8 else 8))}
        addView(sectionHeader("PLAYER TIMER",false),spaced(-1,-2,gap))
        val timers=LinearLayout(this@MainActivity).apply {orientation=LinearLayout.HORIZONTAL}
        durations.forEachIndexed {index,seconds->timers.addView(label(if(seconds==60)"1 minute" else "$seconds seconds",13f,if(preferences.getInt("timer",30)==seconds)GOLD else CREAM).apply {
            gravity=Gravity.CENTER;typeface=AndroidTheme.medium;background=choiceBackground(preferences.getInt("timer",30)==seconds,12f)
            setOnClickListener {preferences.edit().putInt("timer",seconds).apply();showMainMenu()}
        },LinearLayout.LayoutParams(0,dp(44),1f).apply {if(index>0)leftMargin=dp(8)})}
        addView(timers,spaced(-1,-2,8));addView(label("Time to draw, then a fresh timer to play and discard. When it runs out, a card is drawn or discarded for you.",11f,DIM),spaced(-1,-2,8))
        addView(LinearLayout(this@MainActivity).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER;background=GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,intArrayOf(blend(GOLD,Color.WHITE,.24f),GOLD)).apply{cornerRadius=dp(16).toFloat();setStroke(dp(1),AndroidTheme.alpha(Color.WHITE,.25f))}
            addView(GlyphView(this@MainActivity,"spade",PANEL,16f),LinearLayout.LayoutParams(dp(20),dp(24)));addView(label("Deal the cards",20f,PANEL,true).apply{typeface=Typeface.create("serif",Typeface.BOLD)},LinearLayout.LayoutParams(-2,-2).apply{leftMargin=dp(10)})
            contentDescription="Deal the cards";setOnClickListener{startNewMatch()}
        },spaced(-1,dp(54),gap+4))
        if(matchStarted)addView(label("Dealing ends the game in progress.",11f,DIM).apply {gravity=Gravity.CENTER},spaced(-1,-2,gap))
    }
    private fun savedMatchConfiguration(): MatchConfiguration {
        val mode = runCatching { MatchMode.valueOf(preferences.getString("matchMode", MatchMode.FIXED_ROUNDS.name)!!) }.getOrDefault(MatchMode.FIXED_ROUNDS)
        val teams = runCatching { MatchTeams.valueOf(preferences.getString("matchTeams", MatchTeams.INDIVIDUALS.name)!!) }.getOrDefault(MatchTeams.INDIVIDUALS)
        val rounds = preferences.getInt("roundCount", 8).takeIf { it in 1..8 } ?: 8
        return MatchConfiguration(mode, rounds, teams)
    }
    private fun savedPlayerCount(): Int = if (savedMatchConfiguration().teams == MatchTeams.OPPOSITE_PAIRS) 4 else preferences.getInt("players", 2).coerceIn(2, 4)
    private fun matchSetupControls(register: (((() -> Unit)) -> Unit)? = null, onChange: () -> Unit): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        fun refresh(body: () -> Unit) { if(register != null) register(body) else body() }
        addView(sectionHeader("MATCH", false))
        fun choices(items: List<String>, selected: (Int) -> Boolean, onPick: (Int) -> Unit): View = LinearLayout(this@MainActivity).apply {
            orientation = LinearLayout.HORIZONTAL
            items.forEachIndexed { index, title ->
                val tile = label(title, 12f, CREAM).apply {
                    gravity = Gravity.CENTER; typeface = AndroidTheme.medium; contentDescription = title
                    setPadding(dp(4), dp(8), dp(4), dp(8))
                    setOnClickListener { tapSound(); onPick(index); onChange() }
                }
                refresh { val active=selected(index);tile.background=choiceBackground(active,12f);tile.isSelected=active;tile.setTextColor(if(active)GOLD else CREAM) }
                addView(tile, LinearLayout.LayoutParams(0, dp(42), 1f).apply { if (index > 0) leftMargin = dp(8) })
            }
        }
        addView(choices(listOf("Rounds", "One-round Konkan"), { index -> savedMatchConfiguration().mode == if(index==0)MatchMode.FIXED_ROUNDS else MatchMode.SINGLE_KONKAN }) { index ->
            preferences.edit().putString("matchMode", if(index==0) MatchMode.FIXED_ROUNDS.name else MatchMode.SINGLE_KONKAN.name).apply()
        }, spaced(-1, -2, 8))
        val rounds=column()
        rounds.addView(label("Number of rounds", 11f, DIM), spaced(-1, -2, 10))
        for (start in listOf(1, 5)) rounds.addView(choices((start..start+3).map { "$it" }, { savedMatchConfiguration().roundCount == start+it }) { index ->
            preferences.edit().putInt("roundCount", start + index).apply()
        }, spaced(-1, -2, 6))
        addView(rounds)
        refresh { rounds.visibility=if(savedMatchConfiguration().mode==MatchMode.FIXED_ROUNDS)View.VISIBLE else View.GONE }
        val singleNote=label("One round. Every player must finish with Konkan.",11f,DIM)
        addView(singleNote,spaced(-1,-2,8));refresh { singleNote.visibility=if(savedMatchConfiguration().mode==MatchMode.SINGLE_KONKAN)View.VISIBLE else View.GONE }
        addView(choices(listOf("Individual", "2 vs 2 teams"), { index -> savedMatchConfiguration().teams == if(index==0)MatchTeams.INDIVIDUALS else MatchTeams.OPPOSITE_PAIRS }) { index ->
            preferences.edit().putString("matchTeams", if(index==0) MatchTeams.INDIVIDUALS.name else MatchTeams.OPPOSITE_PAIRS.name).apply { if(index==1)putInt("players",4) }.apply()
        }, spaced(-1, -2, 12))
        val teamsNote=label("Four players · You + Dara against Narin + Roj. Partners sit opposite.",11f,DIM)
        addView(teamsNote,spaced(-1,-2,8));refresh { teamsNote.visibility=if(savedMatchConfiguration().teams==MatchTeams.OPPOSITE_PAIRS)View.VISIBLE else View.GONE }
    }
    private fun choiceBackground(selected:Boolean,radius:Float)=rounded(AndroidTheme.alpha(Color.BLACK,if(selected).28f else .12f),AndroidTheme.alpha(GOLD,if(selected)1f else .14f),radius).apply {setStroke(dp(if(selected)1.5f else 1f),AndroidTheme.alpha(GOLD,if(selected)1f else .14f))}
    private fun levelRow(index:Int,selected:Boolean,action:()->Unit):View=LinearLayout(this).apply {
        orientation=LinearLayout.HORIZONTAL;gravity=Gravity.TOP;setPadding(dp(12),dp(10),dp(12),dp(10));background=choiceBackground(selected,14f)
        addView(RadioMarkView(this@MainActivity,selected),LinearLayout.LayoutParams(dp(18),dp(18)).apply {topMargin=dp(2);rightMargin=dp(12)})
        addView(LinearLayout(this@MainActivity).apply {orientation=LinearLayout.VERTICAL
            val line=LinearLayout(this@MainActivity).apply {orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL}
            line.addView(label(levelNames[index],16f,CREAM,true),LinearLayout.LayoutParams(0,-2,1f))
            repeat(3){pip->line.addView(GlyphView(this@MainActivity,"spade",AndroidTheme.alpha(GOLD,if(pip<=index)1f else .22f),9f),LinearLayout.LayoutParams(dp(11),dp(12)))}
            addView(line);addView(label(levelDetails[index],11.5f,DIM),spaced(-1,-2,3))
        },LinearLayout.LayoutParams(0,-2,1f));contentDescription="${levelNames[index]}. ${levelDetails[index]}";setOnClickListener {tapSound();action()}
    }
    private val levelDetails=listOf("Relaxed opponents: they miss chances and throw careless cards.","Solid opponents: they meld, add and take Jokers whenever they can.","Sharp opponents: they plan ahead and avoid feeding you useful cards.")

    private fun leaveMenu() {
        menu?.let { room.removeView(it) }; menu = null; menuShowing = false; showingSetup = false
        table.importantForAccessibility=if(sheet==null)View.IMPORTANT_FOR_ACCESSIBILITY_AUTO else View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        resumeTableIfActive(); table.requestFocus(); immersive()
    }
    private fun resumeTableIfActive() {
        if (activityResumed && !menuShowing && !settingsShowing && !helpShowing && !aboutShowing && !pointsShowing && gameplayPopup==null && !isFinishing && !isDestroyed) controller.resume()
        else controller.pause()
    }
    private fun startNewMatch() {
        matchStarted = true
        controller.newGame(playerCount = savedPlayerCount(), configuration = savedMatchConfiguration(),
            difficulty = savedDifficulty(), turnDuration = preferences.getInt("timer", 30).takeIf { it in durations } ?: 30)
        leaveMenu()
    }
    private fun savedDifficulty(): Difficulty = runCatching { Difficulty.valueOf(preferences.getString("difficulty", "HARD") ?: "HARD") }.getOrDefault(Difficulty.HARD)
    private fun savedOrientation(): String = preferences.getString("orientation", "portrait")
        ?.takeIf { it == "portrait" || it == "landscape" } ?: "portrait"
    private fun applySavedOrientation() {
        val selected = if (savedOrientation() == "landscape") ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        if (requestedOrientation != selected) requestedOrientation = selected
    }
    private fun loadTheme() {
        AndroidTheme.tableTheme=preferences.getString("table","emerald")?.takeIf{it in AndroidTheme.tableKeys}?:"emerald"
        AndroidTheme.soundVolume=preferences.getFloat("volume",.8f).coerceIn(0f,1f)
        AndroidTheme.computerSpeed=preferences.getString("speed","normal")?:"normal"
        AndroidTheme.showHandPoints=preferences.getBoolean("handPoints",true)
    }
    private fun applyArtwork() {
        loadTheme()
        applySavedOrientation()
        controller.paceFactor=AndroidTheme.paceFactor()
        table.cardFaceStyle = preferences.getString("faces", "classic")?.takeIf { it in faceKeys } ?: "classic"
        table.cardBackStyle = preferences.getString("backs", "classic")?.takeIf { it in backKeys } ?: "classic"
        table.soundEnabled = preferences.getBoolean("sound", true)
        AndroidSound.enabled=table.soundEnabled
        table.invalidate()
        if(::room.isInitialized){room.background?.invalidateSelf();controller.onChanged()}
        immersive()
    }

    private fun showSettings() {
        if (isFinishing || isDestroyed) return
        if (settingsShowing) { if (sheetClosing) animateSheet(open = true); return }
        if (helpShowing || aboutShowing || pointsShowing) closeSheet(false)
        settingsShowing=true;controller.pause();renderSettings(0)
    }
    private fun renderSettings(scrollY:Int) {
        settingsRefreshers.clear()
        val body=column().apply{tag="konkan.settings.body"}
        fun bind(refresh:()->Unit){settingsRefreshers.add(refresh);refresh()}
        fun section(title:String){body.addView(sectionHeader(title),spaced(-1,-2,if(body.childCount==0)0 else 34))}
        fun sub(title:String,detail:String?=null,top:Int=14){body.addView(label(title,16f,CREAM,true),spaced(-1,-2,top));if(detail!=null)body.addView(label(detail,12f,DIM),spaced(-1,-2,4))}
        fun save(block:android.content.SharedPreferences.Editor.()->Unit){
            val oldPalette=AndroidTheme.palette
            preferences.edit().apply(block).apply();applyArtwork()
            val newPalette=AndroidTheme.palette
            if(oldPalette!=newPalette){retintTree(sheet,oldPalette,newPalette);retintTree(menu,oldPalette,newPalette)}
            settingsRefreshers.forEach{it()}
            menuNeedsRefresh=menuShowing
            sheet?.invalidate();tapSound()
        }
        // Keep the same preview views and column count when the player rotates this open sheet.
        val available=min(550,resources.configuration.smallestScreenWidthDp.takeIf { it > 0 }
            ?: min(resources.configuration.screenWidthDp, resources.configuration.screenHeightDp))-48
        section("TABLE")
        val themes=grid(AndroidTheme.tableKeys.size,max(1,(available+10)/98)){i->
            ThemeSwatchView(this,AndroidTheme.tableKeys[i],AndroidTheme.tableTheme==AndroidTheme.tableKeys[i]).apply {val swatch=this;bind{swatch.checked=AndroidTheme.tableTheme==AndroidTheme.tableKeys[i];swatch.isSelected=swatch.checked};setOnClickListener {save{putString("table",AndroidTheme.tableKeys[i])}}}
        };body.addView(themes,spaced(-1,-2,14))
        section("CARDS");sub("Card backs","Each pack keeps its own colour, so the two copies of a card stay easy to tell apart.")
        body.addView(grid(backKeys.size,max(1,(available+10)/122)){i->
            val selected=table.cardBackStyle==backKeys[i]
            val tile=LinearLayout(this).apply {orientation=LinearLayout.VERTICAL;gravity=Gravity.CENTER;setPadding(dp(8),dp(12),dp(8),dp(12));background=choiceBackground(selected,14f)
                addView(CardPreviewView(this@MainActivity,back=backKeys[i]),LinearLayout.LayoutParams(dp(82),dp(54)))
                addView(label(backNames[i],11.5f,CREAM).apply {gravity=Gravity.CENTER;minLines=2;maxLines=2},spaced(-1,-2,10))
                contentDescription="${backNames[i]} card backs";setOnClickListener{save{putString("backs",backKeys[i])}}
            }
            FrameLayout(this).apply{
                addView(tile,FrameLayout.LayoutParams(-1,-2))
                val check=GlyphView(this@MainActivity,"check",PANEL,11f).apply{background=rounded(GOLD,Color.TRANSPARENT,20f)}
                addView(check,FrameLayout.LayoutParams(dp(17),dp(17),Gravity.TOP or Gravity.RIGHT).apply{topMargin=dp(5);rightMargin=dp(5)})
                bind{val active=table.cardBackStyle==backKeys[i];tile.background=choiceBackground(active,14f);tile.isSelected=active;check.visibility=if(active)View.VISIBLE else View.INVISIBLE}
            }
        },spaced(-1,-2,14))
        sub("Card faces",top=22)
        faceKeys.forEachIndexed {i,key->
            val selected=table.cardFaceStyle==key
            val row=LinearLayout(this).apply {orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;setPadding(dp(11),dp(11),dp(11),dp(11));background=choiceBackground(selected,12f)}
            row.addView(RadioMarkView(this,selected),LinearLayout.LayoutParams(dp(18),dp(18)).apply {rightMargin=dp(12)})
            row.addView(LinearLayout(this).apply {orientation=LinearLayout.VERTICAL;addView(label(faceNames[i],14f,CREAM).apply {typeface=AndroidTheme.medium});addView(label(faceDetails[i],11.5f,DIM),spaced(-1,-2,2))},LinearLayout.LayoutParams(0,-2,1f).apply {rightMargin=dp(8)})
            row.addView(CardPreviewView(this,face=key),LinearLayout.LayoutParams(dp(52),dp(74)))
            row.contentDescription="${faceNames[i]}. ${faceDetails[i]}";row.setOnClickListener{save{putString("faces",key)}}
            bind{val active=table.cardFaceStyle==key;row.background=choiceBackground(active,12f);row.isSelected=active;(row.getChildAt(0) as RadioMarkView).checked=active}
            body.addView(row,spaced(-1,-2,if(i==0)14 else 8))
        }
        section("SOUND")
        val soundPanel=panel()
        val soundToggle=toggleRow("Sound effects","Dealing, melds, Jokers and your turn.","speaker",table.soundEnabled){save{putBoolean("sound",!table.soundEnabled)}}
        soundPanel.addView(soundToggle)
        bind{updateToggle(soundToggle,"Sound effects",table.soundEnabled)}
        soundPanel.addView(divider(.12f),spaced(-1,dp(1),0))
        val volumeRow=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;setPadding(0,dp(12),0,dp(12));alpha=if(table.soundEnabled)1f else .45f}
        volumeRow.addView(GlyphView(this,"speaker.fill",DIM,12f),LinearLayout.LayoutParams(dp(16),dp(24)))
        val value=label("${(AndroidTheme.soundVolume*100).roundToInt()}%",12f,DIM).apply{typeface=AndroidTheme.mono;gravity=Gravity.RIGHT}
        val slider=SeekBar(this).apply {max=100;progress=(AndroidTheme.soundVolume*100).roundToInt();isEnabled=table.soundEnabled;progressTintList=ColorStateList.valueOf(GOLD);thumbTintList=ColorStateList.valueOf(GOLD)
            setOnSeekBarChangeListener(object:SeekBar.OnSeekBarChangeListener{
                override fun onProgressChanged(bar:SeekBar?,progress:Int,fromUser:Boolean){if(fromUser){AndroidTheme.soundVolume=progress/100f;preferences.edit().putFloat("volume",AndroidTheme.soundVolume).apply();value.text="$progress%"}}
                override fun onStartTrackingTouch(bar:SeekBar?){};override fun onStopTrackingTouch(bar:SeekBar?){tapSound()}
            })
        }
        volumeRow.addView(slider,LinearLayout.LayoutParams(0,dp(30),1f));volumeRow.addView(GlyphView(this,"speaker",DIM,12f),LinearLayout.LayoutParams(dp(16),dp(24)));volumeRow.addView(value,LinearLayout.LayoutParams(dp(40),-2))
        soundPanel.addView(volumeRow);soundPanel.addView(divider(.12f),spaced(-1,dp(1),0))
        val sample=label("▶  Play a sample",13f,GOLD).apply{setPadding(dp(14),dp(9),dp(14),dp(9));background=rounded(AndroidTheme.alpha(GOLD,.1f),AndroidTheme.alpha(GOLD,.45f),100f);setOnClickListener{tapSound()}}
        soundPanel.addView(sample,spaced(-2,-2,12).apply{bottomMargin=dp(12)})
        bind{volumeRow.alpha=if(table.soundEnabled)1f else .45f;slider.isEnabled=table.soundEnabled;slider.progressTintList=ColorStateList.valueOf(GOLD);slider.thumbTintList=ColorStateList.valueOf(GOLD);sample.alpha=if(table.soundEnabled)1f else .45f;sample.isEnabled=table.soundEnabled}
        body.addView(soundPanel,spaced(-1,-2,14))
        section("COMPUTER");sub("Speed","How long the computer players pause between their moves.")
        val speed=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;setPadding(dp(4),dp(4),dp(4),dp(4));background=rounded(AndroidTheme.alpha(Color.BLACK,.22f),AndroidTheme.alpha(GOLD,.18f),100f)}
        listOf("relaxed","normal","fast").forEachIndexed{i,key->
            val option=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER}
            val glyph=GlyphView(this,key,CREAM,15f);val title=label(listOf("Relaxed","Normal","Fast")[i],13f,CREAM)
            option.addView(glyph,LinearLayout.LayoutParams(dp(19),dp(22)));option.addView(title)
            option.setOnClickListener{save{putString("speed",key)}}
            bind{val active=AndroidTheme.computerSpeed==key;option.isSelected=active;option.background=rounded(if(active)GOLD else Color.TRANSPARENT,Color.TRANSPARENT,100f);val ink=if(active)PANEL else CREAM;glyph.ink=ink;title.setTextColor(ink)}
            speed.addView(option,LinearLayout.LayoutParams(0,dp(36),1f).apply{if(i>0)leftMargin=dp(4)})
        }
        body.addView(speed,spaced(-1,-2,14));sub("Level for new games","Takes effect from the next game you deal.",22)
        levels.forEachIndexed{i,level->
            val row=levelRow(i,level==savedDifficulty()){save{putString("difficulty",level.name)}} as LinearLayout
            bind{val active=level==savedDifficulty();row.isSelected=active;row.background=choiceBackground(active,14f);(row.getChildAt(0) as RadioMarkView).checked=active}
            body.addView(row,spaced(-1,-2,if(i==0)14 else 8))
        }
        section("NEXT MATCH")
        sub("Match rules","Takes effect when you start a new match.")
        body.addView(matchSetupControls(register={bind(it)}) {
            settingsRefreshers.forEach{it()};menuNeedsRefresh=menuShowing;sheet?.invalidate()
        },spaced(-1,-2,14))
        section("DISPLAY")
        sub("Screen orientation", "Choose a fixed direction. The game does not rotate automatically.")
        val orientationRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        listOf("portrait", "landscape").forEachIndexed { index, key ->
            val choice = label(if (index == 0) "Portrait" else "Landscape", 14f, CREAM).apply {
                gravity = Gravity.CENTER; typeface = AndroidTheme.medium
                tag = "konkan.orientation.$key"; contentDescription = "${if (index == 0) "Portrait" else "Landscape"} orientation"
                setOnClickListener { save { putString("orientation", key) } }
            }
            bind { val active = savedOrientation() == key; choice.isSelected = active
                choice.background = choiceBackground(active, 12f); choice.setTextColor(if (active) GOLD else CREAM) }
            orientationRow.addView(choice, LinearLayout.LayoutParams(0, dp(44), 1f).apply { if (index > 0) leftMargin = dp(8) })
        }
        body.addView(orientationRow, spaced(-1, -2, 12))
        val pointsToggle=toggleRow("Show hand points","Shows the value of every card in your hand beside the card count.","number",AndroidTheme.showHandPoints){save{putBoolean("handPoints",!AndroidTheme.showHandPoints)}}
        body.addView(panel().apply{addView(pointsToggle)},spaced(-1,-2,14))
        bind{updateToggle(pointsToggle,"Show hand points",AndroidTheme.showHandPoints)}
        section("HELP")
        body.addView(menuRow("How to play — rules with examples","Drawing, opening with 51, Ta7shi, Jokers, Hand and scoring.","book",true){closeSheet(false);showRules()},spaced(-1,-2,14))
        if(matchStarted&&!menuShowing){section("GAME");val game=panel()
            game.addView(actionRow("Start a new match","Deal again from the first round; every score goes back to 0.","undo"){
                present(AlertDialog.Builder(this).setTitle("Start a new match?").setMessage("The current round and all match scores will be reset.").setNegativeButton("Cancel",null).setPositiveButton("Start a new match"){_,_->closeSheet(false);controller.newGame(playerCount=savedPlayerCount(),difficulty=savedDifficulty(),configuration=savedMatchConfiguration());leaveMenu()}.create())
            });game.addView(divider(.12f),spaced(-1,dp(1),0));game.addView(actionRow("Back to main menu","Leave this table for the start screen.","house"){closeSheet(false);showMainMenu()});body.addView(game,spaced(-1,-2,14))
        }
        section("ABOUT")
        body.addView(menuRow("About Konkan","The game, developer and contact details","person") {showAbout()},spaced(-1,-2,14))
        showSheet("Settings","Your table, your cards, your pace.",body,scrollY)
    }

    private fun showAbout() {
        if(isFinishing || isDestroyed)return
        if(aboutShowing){if(sheetClosing)animateSheet(open=true);return}
        if(sheet!=null)closeSheet(false)
        aboutShowing=true;controller.pause()
        val body=column().apply { tag="konkan.about.body";setPadding(dp(24),dp(22),dp(24),dp(28)) }
        body.addView(sectionHeader("THE IRAQI CARD ROOM"))
        body.addView(label("Classic cards. Your table.",24f,CREAM,true),spaced(-1,-2,16))
        body.addView(label("Konkan brings the Iraqi card game to your own card room. Arrange runs and sets, open with 51, and play for a winning Konkan hand.",15f,DIM).apply { setLineSpacing(dp(4).toFloat(),1f) },spaced(-1,-2,10))
        body.addView(label("Play offline against local opponents. Choose 2–4 players, 1–8 rounds, a one-round Konkan game, or opposite-seat teams.",14f,DIM).apply { setLineSpacing(dp(4).toFloat(),1f) },spaced(-1,-2,12))
        val version=packageManager.getPackageInfo(packageName,0).versionName.orEmpty()
        body.addView(label("Version $version",12f,GOLD),spaced(-1,-2,14))
        body.addView(sectionHeader("DEVELOPER"),spaced(-1,-2,30))
        val portrait=DeveloperPortraitView(this)
        body.addView(portrait,LinearLayout.LayoutParams(dp(116),dp(116)).apply { gravity=Gravity.CENTER_HORIZONTAL;topMargin=dp(22) })
        body.addView(label(DeveloperProfile.name,25f,CREAM,true).apply { gravity=Gravity.CENTER },spaced(-1,-2,14))
        body.addView(label(DeveloperProfile.title,13f,GOLD).apply { gravity=Gravity.CENTER },spaced(-1,-2,6))
        body.addView(label(DeveloperProfile.bio,14f,DIM).apply { setLineSpacing(dp(4).toFloat(),1f) },spaced(-1,-2,18))
        body.addView(sectionHeader("GET IN TOUCH"),spaced(-1,-2,28))
        DeveloperProfile.contacts.forEach { (title,detail,url) ->
            body.addView(menuRow(title,detail,if(title=="Website")"house" else "person") { openDeveloperLink(url) },spaced(-1,-2,10))
        }
        body.addView(label("© 2019–2026 Taha Sardar",12f,DIM).apply { gravity=Gravity.CENTER },spaced(-1,-2,24))
        showSheet("About Konkan","The game and its developer.",body)
    }

    private fun showPoints() {
        if (isFinishing || isDestroyed) return
        if (pointsShowing) { if (sheetClosing) animateSheet(open = true); return }
        if (sheet != null) closeSheet(false)
        pointsShowing = true
        controller.pause()
        val body = column().apply {
            tag = "konkan.points.body"
            setPadding(dp(24), dp(20), dp(24), dp(28))
        }
        body.addView(sectionHeader("THIS ROUND"))
        body.addView(label(controller.roundSummary, 16f, CREAM).apply {
            typeface = AndroidTheme.medium
            setLineSpacing(dp(3).toFloat(), 1f)
        }, spaced(-1, -2, 12))
        controller.matchWinnerName?.let { winner ->
            body.addView(label("$winner wins the match", 16f, GOLD), spaced(-1, -2, 10))
        }
        val teams = controller.configuration.teams == MatchTeams.OPPOSITE_PAIRS
        body.addView(sectionHeader(if (teams) "TEAM POINTS" else "PLAYER POINTS"), spaced(-1, -2, 28))
        for (standing in controller.matchStandings) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(16), dp(16), dp(16), dp(16))
                background = rounded(AndroidTheme.alpha(Color.BLACK, .16f), AndroidTheme.alpha(GOLD, .2f), 16f)
            }
            row.addView(label(standing.name, 16f, CREAM).apply {
                typeface = AndroidTheme.medium
                maxLines = 2
            }, LinearLayout.LayoutParams(0, -2, 1f).apply { rightMargin = dp(12) })
            row.addView(label(standing.score.toString(), 27f, GOLD, true).apply {
                typeface = AndroidTheme.serif
            }, LinearLayout.LayoutParams(-2, -2))
            row.addView(label("pts", 11f, DIM), LinearLayout.LayoutParams(-2, -2).apply { leftMargin = dp(6) })
            body.addView(row, spaced(-1, -2, 10))
        }
        body.addView(label("Totals from completed rounds.", 11f, DIM), spaced(-1, -2, 14))
        showSheet("Points", controller.roundLabel, body)
    }
    private fun openDeveloperLink(url:String) {
        val uri=Uri.parse(url)
        try { startActivity(Intent(if(uri.scheme=="mailto")Intent.ACTION_SENDTO else Intent.ACTION_VIEW,uri)) }
        catch(_:ActivityNotFoundException) {
            val clipboard=getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Developer contact",url.removePrefix("mailto:")))
            android.widget.Toast.makeText(this,"Contact copied",android.widget.Toast.LENGTH_SHORT).show()
        }
    }
    private val faceDetails=listOf("The original printed deck and familiar suit patterns.","Illustrated royal portraits with the classic card layout.","Kurdish court portraits and decorative detail.","Arab court portraits and decorative detail.","Neymar, Ronaldo, Messi and Suárez as the court characters.","Kevin Hart, Shakira, The Rock and Margot Robbie.")
    private fun sectionHeader(title:String,rule:Boolean=true):View=LinearLayout(this).apply {orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL
        addView(label(title,10f,GOLD).apply{letterSpacing=.2f;typeface=Typeface.DEFAULT_BOLD})
        if(rule)addView(divider(.2f),LinearLayout.LayoutParams(0,dp(1),1f).apply{leftMargin=dp(10)})
    }
    private fun panel()=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;setPadding(dp(16),0,dp(16),0);background=rounded(AndroidTheme.alpha(Color.BLACK,.16f),AndroidTheme.alpha(GOLD,.13f),16f)}
    private fun divider(opacity:Float)=View(this).apply{setBackgroundColor(AndroidTheme.alpha(GOLD,opacity))}
    private fun toggleRow(title:String,detail:String,icon:String,selected:Boolean,action:()->Unit):View=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;setPadding(0,dp(12),0,dp(12))
        addView(GlyphView(this@MainActivity,icon,GOLD,14f),LinearLayout.LayoutParams(dp(22),dp(22)).apply{rightMargin=dp(12)})
        addView(LinearLayout(this@MainActivity).apply{orientation=LinearLayout.VERTICAL;addView(label(title,14f,CREAM).apply{typeface=AndroidTheme.medium});addView(label(detail,11.5f,DIM),spaced(-1,-2,2))},LinearLayout.LayoutParams(0,-2,1f).apply{rightMargin=dp(8)})
        addView(ToggleMarkView(this@MainActivity,selected),LinearLayout.LayoutParams(dp(51),dp(31)));contentDescription="$title, ${if(selected)"on" else "off"}";setOnClickListener{tapSound();action()}
    }
    private fun actionRow(title:String,detail:String,icon:String,action:()->Unit):View=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;setPadding(0,dp(13),0,dp(13))
        addView(GlyphView(this@MainActivity,icon,GOLD,15f),LinearLayout.LayoutParams(dp(22),dp(25)).apply{rightMargin=dp(12)})
        addView(LinearLayout(this@MainActivity).apply{orientation=LinearLayout.VERTICAL;addView(label(title,15f,CREAM).apply{typeface=AndroidTheme.medium});addView(label(detail,11.5f,DIM),spaced(-1,-2,3))},LinearLayout.LayoutParams(0,-2,1f));addView(GlyphView(this@MainActivity,"chevron",AndroidTheme.alpha(DIM,.7f),11f),LinearLayout.LayoutParams(dp(16),dp(20)));setOnClickListener{action()}
    }
    private fun grid(count:Int,columns:Int,factory:(Int)->View):View=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL
        for(start in 0 until count step columns){val row=LinearLayout(this@MainActivity).apply{orientation=LinearLayout.HORIZONTAL;isBaselineAligned=false}
            for(offset in 0 until columns){val item=if(start+offset<count)factory(start+offset) else View(this@MainActivity);row.addView(item,LinearLayout.LayoutParams(0,-2,1f).apply{if(offset>0)leftMargin=dp(10)})}
            addView(row,spaced(-1,-2,if(start==0)0 else 10))
        }
    }
    private fun showSheet(title:String,subtitle:String,body:View,scrollY:Int=0){
        val overlay=FrameLayout(this).apply{isClickable=true;tag=if(settingsShowing)"konkan.settings.sheet" else if(aboutShowing)"konkan.about.sheet" else if(pointsShowing)"konkan.points.sheet" else "konkan.help.sheet"}
        val surface=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;background=RoomFeltDrawable(resources.displayMetrics.density);clipToOutline=true
            outlineProvider=object:android.view.ViewOutlineProvider(){override fun getOutline(view:View,outline:Outline){val radius=dp(36);outline.setRoundRect(0,0,view.width,view.height+radius,radius.toFloat())}}
        }
        val header=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;setPadding(dp(24),dp(24),dp(24),dp(24))}
        header.addView(LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;addView(label(title,27f,CREAM,true));addView(label(subtitle,12f,DIM),spaced(-1,-2,7))},LinearLayout.LayoutParams(0,-2,1f))
        header.addView(GlyphView(this,"cross",PANEL,16f).apply{contentDescription="Close";background=rounded(DIM,Color.TRANSPARENT,30f);setOnClickListener{closeSheet()}},LinearLayout.LayoutParams(dp(24),dp(24)))
        surface.addView(header);surface.addView(divider(.2f),LinearLayout.LayoutParams(-1,dp(1)))
        val scroll=ScrollView(this).apply{isVerticalScrollBarEnabled=false;addView(body,FrameLayout.LayoutParams(-1,-2))};surface.addView(scroll,LinearLayout.LayoutParams(-1,0,1f))
        attachSheet(overlay, surface, scroll, guide = false)
        scroll.post{scroll.scrollTo(0,scrollY)}
    }
    private fun closeSheet(resume:Boolean=true){
        val overlay = sheet ?: return
        if (!resume) { cancelSheetAnimation(); finishSheetClose(overlay, false); return }
        if (!sheetClosing) animateSheet(open = false, resume = true)
    }
    private fun finishSheetClose(overlay: View, resume: Boolean) {
        if (sheet !== overlay) return
        room.removeView(overlay);sheet=null;sheetScroll=null;sheetSurface=null;sheetScrim=null;sheetClosing=false
        settingsShowing=false;helpShowing=false;aboutShowing=false;pointsShowing=false
        guidePainter?.dispose();guidePainter=null;guideCardViews.clear();settingsRefreshers.clear()
        if(menuNeedsRefresh&&menuShowing){menuNeedsRefresh=false;showMainMenu()}
        table.importantForAccessibility=if(menuShowing)View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        menu?.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        immersive()
        if(resume)resumeTableIfActive()
    }
    private fun attachSheet(overlay: FrameLayout, surface: View, scroll: ScrollView, guide: Boolean) {
        cancelSheetAnimation()
        sheet?.let { room.removeView(it) }
        val scrim = ColorDrawable(Color.BLACK).apply { alpha = 0 }
        overlay.background = scrim
        overlay.setOnClickListener { closeSheet() }; surface.isClickable = true
        surface.alpha = 0f; surface.translationY = room.height.toFloat()
        overlay.addView(surface, FrameLayout.LayoutParams(-1, -1))
        sheet = overlay; sheetSurface = surface; sheetScroll = scroll; sheetScrim = scrim; sheetIsGuide = guide
        room.addView(overlay, safeOverlayParams())
        layoutSheetSurface()
        immersive()
        table.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        menu?.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        animateSheet(open = true)
    }
    private fun layoutSheetSurface() {
        val surface = sheetSurface ?: return
        if (!::room.isInitialized || room.width <= 0 || room.height <= 0) return
        val wide = resources.configuration.screenWidthDp >= 700
        val availableWidth = (room.width - room.paddingLeft - room.paddingRight).coerceAtLeast(dp(120))
        val availableHeight = (room.height - room.paddingTop - room.paddingBottom - bottomInsetPx).coerceAtLeast(dp(120))
        val width = if (wide) min(dp(if (sheetIsGuide) 920 else 550), availableWidth - dp(32)) else -1
        val height = if (wide) min(dp(if (sheetIsGuide) 740 else 700), availableHeight - dp(32)) else -1
        val gravity = if (wide) Gravity.CENTER else Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
        val margin = if (wide) 0 else dp(16)
        val old = surface.layoutParams as FrameLayout.LayoutParams
        if (old.width != width || old.height != height || old.gravity != gravity || old.topMargin != margin) {
            surface.layoutParams = FrameLayout.LayoutParams(width, height, gravity).apply { topMargin = margin }
        }
    }
    private fun cancelSheetAnimation() {
        sheetTransition++
        sheetAnimation?.removeAllListeners(); sheetAnimation?.cancel(); sheetAnimation = null
        sheetSurface?.setLayerType(View.LAYER_TYPE_NONE, null)
    }
    private fun animateSheet(open: Boolean, resume: Boolean = true) {
        val overlay = sheet ?: return
        val surface = sheetSurface ?: return
        val scrim = sheetScrim ?: return
        cancelSheetAnimation()
        val transition = sheetTransition
        sheetClosing = !open
        val start: () -> Unit = start@ {
            if (sheet !== overlay || sheetTransition != transition || isDestroyed) return@start
            val below = max(surface.height, overlay.height - surface.top).coerceAtLeast(dp(1)).toFloat()
            if (open && surface.alpha == 0f) surface.translationY = below
            surface.setLayerType(View.LAYER_TYPE_HARDWARE, null)
            val animation = AnimatorSet().apply {
                playTogether(ObjectAnimator.ofFloat(surface, View.TRANSLATION_Y, surface.translationY, if (open) 0f else below),
                    ObjectAnimator.ofFloat(surface, View.ALPHA, surface.alpha, if (open) 1f else 0f),
                    ObjectAnimator.ofInt(scrim, "alpha", scrim.alpha, if (open) 90 else 0))
                duration = if (ValueAnimator.areAnimatorsEnabled()) { if (open) 260L else 220L } else 0L
                interpolator = PathInterpolator(.2f, .8f, .2f, 1f)
                addListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) {
                        if (sheet !== overlay || sheetTransition != transition) return
                        sheetAnimation = null; surface.setLayerType(View.LAYER_TYPE_NONE, null)
                        if (!open) finishSheetClose(overlay, resume)
                    }
                })
            }
            sheetAnimation = animation; animation.start()
        }
        if (surface.isLaidOut && surface.height > 0) start()
        else surface.addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
            override fun onLayoutChange(v: View, l: Int, t: Int, r: Int, b: Int, ol: Int, ot: Int, or: Int, ob: Int) {
                if (b <= t || r <= l) return
                v.removeOnLayoutChangeListener(this); start()
            }
        })
    }
    private fun tapSound(){AndroidSound.play("tap")}
    private fun updateToggle(view:View,title:String,enabled:Boolean){
        val row=view as LinearLayout;(row.getChildAt(row.childCount-1) as ToggleMarkView).checked=enabled
        row.contentDescription="$title, ${if(enabled)"on" else "off"}";row.isSelected=enabled
    }
    /** Recolor existing native views; selecting a preference never detaches the sheet or a preview. */
    private fun retintTree(view:View?,old:AndroidTheme.Palette,new:AndroidTheme.Palette){
        if(view==null)return
        when(val bg=view.background){
            is PaletteRoundedDrawable->bg.retint(old,new)
            is GradientDrawable->{bg.colors?.let{colors->bg.colors=colors.map{AndroidTheme.retint(it,old,new)}.toIntArray()}}
            is android.graphics.drawable.ColorDrawable->if(bg !== sheetScrim)bg.color=AndroidTheme.retint(bg.color,old,new)
        }
        if(view is TextView)view.setTextColor(AndroidTheme.retint(view.currentTextColor,old,new))
        if(view is GlyphView)view.ink=AndroidTheme.retint(view.ink,old,new)
        if(view is ViewGroup)for(i in 0 until view.childCount)retintTree(view.getChildAt(i),old,new)
        view.invalidate()
    }
    private fun blend(a:Int,b:Int,f:Float)=Color.rgb((Color.red(a)*(1-f)+Color.red(b)*f).roundToInt(),(Color.green(a)*(1-f)+Color.green(b)*f).roundToInt(),(Color.blue(a)*(1-f)+Color.blue(b)*f).roundToInt())

    /** The same illustrated, indexed guide as RulesHelpView on Apple platforms. */
    private fun showRules() {
        if (isFinishing || isDestroyed) return
        if (helpShowing) { if (sheetClosing) animateSheet(open = true); return }
        if (settingsShowing || aboutShowing || pointsShowing) closeSheet(false)
        helpShowing=true;controller.pause()
        guidePainter?.dispose();guideCardViews.clear()
        val painter=CardPainter(this).apply{faceStyle=table.cardFaceStyle;backStyle=table.cardBackStyle;onReady={guideCardViews.forEach{it.postInvalidateOnAnimation()}}}
        guidePainter=painter
        val headings=mutableListOf<View>()
        val body=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;setPadding(dp(16),dp(20),dp(16),dp(28))}
        var current:LinearLayout=body
        fun text(value:String,size:Float=16f,ink:Int=CREAM,serif:Boolean=false):TextView=label(value.replace("**",""),size,ink,serif).apply{
            if(value.contains("**")){val rich=android.text.SpannableStringBuilder();var bold=false;value.split("**").forEach{piece->val start=rich.length;rich.append(piece);if(bold)rich.setSpan(android.text.style.StyleSpan(Typeface.BOLD),start,rich.length,android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);bold=!bold};setText(rich)}
            setLineSpacing(dp(if(size>=15)4 else 2).toFloat(),1f)
        }
        fun para(value:String,small:Boolean=false){current.addView(text(value,if(small)13f else 16f,if(small)DIM else CREAM),spaced(-1,-2,16))}
        fun bullet(value:String){val row=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.TOP}
            row.addView(text("♦",13f,GOLD),LinearLayout.LayoutParams(dp(18),-2).apply{topMargin=dp(2)});row.addView(text(value),LinearLayout.LayoutParams(0,-2,1f));current.addView(row,spaced(-1,-2,10))}
        fun sub(value:String){current.addView(text(value.uppercase(),13f,GOLD).apply{typeface=AndroidTheme.medium;letterSpacing=.13f},spaced(-1,-2,22))}
        fun callout(title:String,value:String,icon:String="help"){
            val box=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;setPadding(dp(16),dp(16),dp(16),dp(16));background=rounded(AndroidTheme.alpha(GOLD,.075f),AndroidTheme.alpha(GOLD,.25f),14f)}
            val titleRow=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;addView(GlyphView(this@MainActivity,icon,GOLD,17f),LinearLayout.LayoutParams(dp(20),dp(22)));addView(text(title,17f,GOLD,true),LinearLayout.LayoutParams(0,-2,1f).apply{leftMargin=dp(10)})}
            box.addView(titleRow);box.addView(text(value,15f),spaced(-1,-2,8));current.addView(box,spaced(-1,-2,16))
        }
        fun cards(specs:String,caption:String?=null,points:String?=null,valid:Boolean=true){
            val row=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;setPadding(dp(12),dp(13),dp(12),dp(13));background=rounded(AndroidTheme.alpha(Color.BLACK,.16f),AndroidTheme.alpha(GOLD,.14f),12f)}
            val display=GuideCardsView(this,painter,specs).also{guideCardViews.add(it)};row.addView(display,LinearLayout.LayoutParams(-1,-2))
            if(caption!=null){val verdict=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL}
                val tint=if(valid)AndroidTheme.palette.ready else Color.rgb(232,128,120)
                verdict.addView(GlyphView(this,if(valid)"check" else "cross",tint,11f).apply{background=rounded(AndroidTheme.alpha(tint,.15f),AndroidTheme.alpha(tint,.6f),20f)},LinearLayout.LayoutParams(dp(24),dp(24)))
                verdict.addView(text(caption,15f),LinearLayout.LayoutParams(0,-2,1f).apply{leftMargin=dp(10)})
                if(points!=null)verdict.addView(text(points,14f,if(valid)GOLD else DIM).apply{typeface=AndroidTheme.mono;setPadding(dp(9),dp(4),dp(9),dp(4));background=rounded(AndroidTheme.alpha(GOLD,.12f),AndroidTheme.alpha(GOLD,.38f),20f)},LinearLayout.LayoutParams(-2,-2).apply{leftMargin=dp(7)})
                row.addView(verdict,spaced(-1,-2,12))
            }
            row.contentDescription=listOfNotNull(specs.replace("JK","Joker"),caption,points?.let{"$it points"}).joinToString(". ")
            row.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_YES;row.descendantFocusability=ViewGroup.FOCUS_BLOCK_DESCENDANTS
            current.addView(row,spaced(-1,-2,10))
        }
        fun section(index:Int){
            current=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL};body.addView(current,spaced(-1,-2,if(index==0)0 else 44))
            val heading=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL}
            heading.addView(text("${index+1}",13f,GOLD,true).apply{gravity=Gravity.CENTER;background=rounded(Color.TRANSPARENT,AndroidTheme.alpha(GOLD,.55f),22f)},LinearLayout.LayoutParams(dp(34),dp(34)))
            heading.addView(text(GUIDE_TITLES[index],22f,CREAM,true),LinearLayout.LayoutParams(0,-2,1f).apply{leftMargin=dp(12)})
            if(Build.VERSION.SDK_INT>=28)heading.isAccessibilityHeading=true;headings.add(current);current.addView(heading);current.addView(divider(.35f),spaced(-1,dp(1),10))
        }
        section(0)
        current.addView(LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;gravity=Gravity.CENTER;setPadding(dp(16),dp(22),dp(16),dp(22));background=rounded(AndroidTheme.alpha(GOLD,.06f),AndroidTheme.alpha(GOLD,.16f),18f)
            addView(GuideCardsView(this@MainActivity,painter,"5♠ 6♠ 7♠ JK K♥ K♣ K♦",fan=true).also{guideCardViews.add(it)},LinearLayout.LayoutParams(-1,dp(100)))
            addView(text("Make runs and sets. Empty your hand first.",19f,CREAM,true).apply{gravity=Gravity.CENTER},spaced(-1,-2,14));addView(text("A rummy game for 2 to 4 players",13f,DIM).apply{gravity=Gravity.CENTER},spaced(-1,-2,7))
        },spaced(-1,-2,18))
        para("Konkan is the rummy game of Iraqi and Kurdish card tables. Collect your cards into **runs** and **sets**, lay them on the table, and be the first to **empty your hand**. Penalty totals decide the final-round roles. The final points challenge or a valid Konkan finish decides the match winner.")
        val facts=listOf("2–4" to "Players","106" to "Cards","14" to "Cards each","51" to "To open","8" to "Default rounds")
        current.addView(grid(facts.size,max(1,(resources.configuration.screenWidthDp-22)/106)){i->LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;gravity=Gravity.CENTER;setPadding(dp(8),dp(12),dp(8),dp(12));background=rounded(AndroidTheme.alpha(Color.BLACK,.16f),AndroidTheme.alpha(GOLD,.14f),12f);addView(text(facts[i].first,22f,GOLD,true));addView(text(facts[i].second.uppercase(),9f,DIM).apply{letterSpacing=.15f},spaced(-1,-2,5))}},spaced(-1,-2,16))
        section(1)
        para("Konkan is played with **two full packs and two Jokers: 106 cards**. The two packs have different backs (red and blue on the classic cards), so every card exists twice: there are two K♥ and two 7♣. The two packs remain identifiable by their card backs.")
        cards("BK BK + K♥ K♥ + JK JK")
        bullet("**2 to 4 players**: you and one to three computer opponents.")
        bullet("Everyone gets **14 cards**. The player who starts gets **15** and throws one onto the discard pile: no drawing and no melding on that first move.")
        bullet("Cards are dealt **three at a time** in ordinary and extra rounds, **two at a time** in the final or one-round Konkan game. Everyone receives 14; the starter takes a 15th.")
        bullet("The remaining cards wait face down in the middle: the **stock**.")
        bullet("Play passes to the **right**. The **winner** of a round starts the next one.")
        bullet("When the stock runs out, all but the top discard are shuffled into a new stock.")
        section(2)
        para("Players take turns, and every turn has the same three steps:")
        listOf("1 · DRAW" to "Take one card from the stock or the top of the discard pile.","2 · PLAY" to "Lay new melds or, once open, add cards to the table. You may also play nothing.","3 · DISCARD" to "Throw one card onto the discard pile. Your turn is over.").forEach{(title,detail)->callout(title,detail,if(title.startsWith("1"))"cards" else if(title.startsWith("2"))"meld" else "undo")}
        callout("Your player timer","Choose **15 seconds, 30 seconds or 1 minute** when creating a game. Each player gets that time to draw, then a fresh timer to meld and discard. If time runs out, the game draws from the stock or discards one legal card. Incomplete staged moves return to your hand; an unusable discard pickup is put back and replaced from the stock. The timer starts after the deal.","timer")
        callout("The starter’s first move","With 15 cards, the starter skips drawing and melding: just throw one card onto the discard pile, and play moves on.","cards")
        section(3)
        para("A **meld** is a group of three or more cards that belong together. There are two kinds.");sub("Runs")
        para("Three or more cards of **one suit, in order**. Ace can go low (A-2-3) or high (Q-K-A), never in the middle. The longest run goes from Ace to Ace: 14 cards.")
        cards("A♣ 2♣ 3♣","Ace low: A-2-3","15");cards("Q♥ K♥ A♥","Ace high: Q-K-A","30")
        cards("K♥ A♥ 2♥","Never K-A-2: a run can’t turn the corner",valid=false);cards("9♦ 10♦ J♦ Q♦ K♦","As long as you like","49")
        cards("5♠ 6♥ 7♠","Mixed suits",valid=false);cards("9♥ 10♥ Q♥","A gap: the J♥ is missing",valid=false)
        cards("A♠ 2♠ 3♠ 4♠ 5♠ 6♠ 7♠ 8♠ 9♠ 10♠ J♠ Q♠ K♠ A♠","Ace to Ace: the longest run, 14 cards","104")
        sub("Sets");para("Three or four cards of **the same rank**, each in a **different suit**. Two identical cards from different packs never belong in the same set.")
        cards("7♦ 7♣ 7♠","Three of a kind, three suits","21");cards("K♠ K♥ K♦ K♣","All four suits: a complete set","40")
        cards("7♦ 7♦ 7♣","Same suit twice, even from two packs",valid=false);cards("J♥ J♦","Only two cards",valid=false)
        callout("Up to two Jokers","A Joker can fill any place in a run or set, with at most **two Jokers in one meld**. More about Jokers in section 9.","spade")
        section(4)
        para("Card points are used to reach **51** when you open, and as **penalties** for cards still in hand when someone else finishes.")
        cards("2♦ 7♣ 10♥","Number cards · their face value","2–10");cards("J♠ Q♥ K♣","Jack, Queen, King · ten each","10")
        cards("A♦","Ace · ten everywhere, low or high, in a set or in hand","10");cards("JK","In a meld, its represented card; left in hand, only 2","2")
        cards("A♣ 2♣ 3♣","10 + 2 + 3: the Ace is 10, even when low","15");cards("Q♠ K♠ A♠","10 + 10 + 10","30");cards("5♦ JK=6♦ 7♦","5 + 6 + 7: the Joker counts as the 6♦","18")
        section(5)
        para("The game reads your hand **from left to right**, just as you hold real cards. A meld only counts when its cards **sit right next to each other**: it gets a **green box** with its points. Drag cards side by side to build your melds.")
        cards("A♣ 2♣ 3♣","Side by side, in order: it counts","15");cards("3♣ 2♣ A♣","High to low counts too","15");cards("2♣ A♣ 3♣","Held like this, it doesn’t: not in order",valid=false)
        cards("Q♣ Q♠ Q♥","A set’s cards can be in any order","30");cards("7♦ 7♣ 5♥ 7♠","The 5♥ splits the 7s: no meld",valid=false)
        sub("A Joker between two groups");para("A Joker between two groups it could complete **joins the group before it**, on its left. Move it to the other side to give it to the other group.")
        cards("8♦ 8♠ JK + 9♣ 9♥","The Joker joins the 8s on its left","24");cards("8♦ 8♠ + 9♣ 9♥ JK","Put it after the 9s to give it to them","27")
        sub("Your own groups");para("Cards gathered with **Group & front** stay together when they make a meld: the game never splits them to make a different meld. The **next card in sequence**, placed beside a grouped run, still joins it.")
        cards("7♠ 8♠ 9♠ 10♠ J♠","J♠ beside your grouped 7♠–10♠ extends it","44");para("Pairs and loose cards are fine to keep. They just don’t count yet.",true)
        section(6)
        para("Your first lay-down is called **opening**. In that one turn, the **new melds you lay must add up to at least 51 points**. Lay as many melds as you need: their points add together.")
        cards("Q♥ K♥ A♥ + 7♦ 7♣ 7♠","30 + 21 = 51: you’re open!","51");cards("5♠ 6♠ JK=7♠ 8♠ + J♦ J♣ J♥","The Joker counts as the 7♠: 56, open","56")
        cards("A♣ 2♣ 3♣ + 9♦ 9♣ 9♠","Only 42: not enough to open yet","42",false)
        bullet("In normal points play, open before adding or taking a Joker. A Konkan contract instead permits one pre-opening Ta7shi card, never a Joker swap.");bullet("Once open, any new meld is fine, however small, and you may add to every meld on the table.")
        bullet("Melds you lay wait until you discard, and **↩ Undo** takes them back. The turn can’t end below 51.");bullet("The points beside your hand are only a guide: nothing goes down until you tap **Meld** or **Meld all**.")
        section(7)
        para("Once open, on your turn you may add cards to **any table meld**, yours or an opponent’s. This is **Ta7shi**. A run grows at either end; a set grows to four cards.")
        cards("5♠ 6♠ 7♠ + 8♠","8♠ joins the end of the run");cards("4♠ + 5♠ 6♠ 7♠","…or 4♠ joins the front")
        cards("Q♥ K♥ A♥ + 2♥","Nothing can follow a high Ace",valid=false);cards("9♠ 9♥ 9♦ + 9♦","A set can’t take the same suit twice",valid=false)
        callout("Normal completed melds leave the table","A set’s **fourth card**, by Ta7shi or laid all at once, sends the whole set, a Joker too, into the **discard pile**. A run keeps growing until **Ace to Ace** (A 2 … K A, 14 cards); then all 14 cards go there too. **Exception:** new melds in a declared or required Konkan finish all stay face-up on the table, including completed four-card sets. An early Ta7shi completing an older meld still sends that older meld to the pile.","cards")
        cards("9♠ 9♥ 9♦ + 9♣","The fourth 9 completes it: all four go to the discard pile");cards("K♠ K♥ K♦ K♣","Four at once still count 40 toward your 51","40")
        bullet("Ta7shi in your finishing turn makes the finish a **Win**, never a **Hand**.")
        section(8)
        para("A Joker stands for **any card** in a run or set, with at most **two Jokers in one meld**. It is worth the card it stands for. Caught in your hand, it costs only **2**.")
        cards("5♦ JK=6♦ 7♦","In a run it fills the gap: here the 6♦","18");cards("8♣ 8♥ JK=8♠","In a set you choose its suit: here the 8♠","24");cards("JK=5♣ 6♣ JK=7♣","Two Jokers: the most one meld can hold","18")
        sub("Choosing a set Joker’s suit");para("When you lay a set with a Joker, the game asks which card it stands for. Choose with care: that exact card can take the Joker later.")
        sub("Taking a Joker");para("Whoever lays **the exact card a Joker stands for** takes it into their hand. Once open, **keep it for later or play it now**; you do not have to meld it again that turn. It works in runs too.")
        cards("8♣ 8♥ JK=8♠ + 8♠ → JK","Lay the exact 8♠ and take the Joker");cards("Q♣ K♣ JK=A♣","Play it in a new meld if you want","30");cards("JK","Or keep the taken Joker for a later turn")
        cards("8♣ 8♥ JK=8♠ + 8♦","Any other suit completes the set: all four, the Joker too, go to the pile")
        section(9)
        para("Instead of drawing from stock, take the **top discard**. It is yours to **keep in hand**: you do not have to meld it straight away.")
        cards("Q♥ → 4♣ 9♦ Q♥","Take it and keep it for later");cards("Q♥ → Q♥","Throwing that same card straight back",valid=false);cards("Q♥ K♥ A♥ + 7♦ 7♣ 7♠","Not open yet? Then open this same turn","51")
        bullet("You can’t throw the card you just took straight back in the same turn.");bullet("**Normal points player not open yet?** Open with 51 that same turn, using that card or other cards. Konkan players can keep collecting while closed, within their discard limit.");bullet("A card drawn from the face-down stock can’t be put back.")
        callout("Put back","Took the discard but can’t open? Tap **Put back**: it goes back on the pile, anything laid returns to your hand, then you draw from stock.","undo")
        section(10)
        para("To finish, lay your cards until **one is left**, then discard that last card. Your hand is empty: you win the round! You always need the final discard, so you can’t meld your very last card.")
        callout("Win","Play new melds and Ta7shi, then discard the final card. Unopened opponents pay 100; opened opponents count their remaining cards.","check")
        callout("14-card Hand bonus","All 14 cards go into **new melds in one move**, before any earlier drop, with no Ta7shi or Joker swap. Discard the 15th. Only unopened opponents pay double: **200**.","spade")
        cards("A♣ 2♣ 3♣ 4♣ + 7♦ 7♣ 7♠ + Q♥ K♥ A♥ + 9♠ 10♠ J♠ Q♠ → 5♥","A Hand: all 14 in one move, no meld before, no Ta7shi","Hand")
        cards("Q♥ K♥ A♥","Melding all of them leaves nothing to throw",valid=false)
        para("For a normal win, **play your melds and Ta7shi**, then discard the last card. During normal play, a **Hand** button appears only for a true Hand: all 14 cards are in new green-boxed melds, one final discard remains, and you have laid no cards earlier in the round or turn.")
        section(11)
        para("Konkan counts **penalty points**: the lower your total, the better. When a round ends:")
        callout("The winner · 0","The player who finishes pays nothing.","check");callout("Opened · card points","Count the cards left in hand. Numbers keep their value; Jack, Queen, King and Ace are 10; a Joker is 2.","cards")
        callout("Unopened · 100 / 200","An unopened player pays 100 after a normal Win, or 200 after a Hand.","spade")
        sub("Worked example: after a Hand");para("You finish with a **Hand**. Narin had opened and still holds three cards; Dara never opened.")
        cards("K♣ 4♦ JK","Narin · opened · 10 + 4 + 2","16");para("Narin pays **16**. Dara never opened and pays **200**. After a normal Win, Dara would pay 100 and Narin still 16.",true)
        section(12)
        para("Choose **1–8 rounds** (default **8**), or a separate **one-round Konkan** game where everyone must finish Konkan. Choosing **one normal round** deals **three cards at a time**, and the round winner wins the match. All players stay in the match. The previous round’s winner starts the next round.")
        callout("The last two rounds","In a five-round match, round 4 is Extra Konkan and round 5 is Final Konkan. In an eight-round match they are rounds 7 and 8.","cards")
        callout("Extra Konkan","A side above the lowest score may say **I am Konkan** at the beginning of its player’s turn, before drawing. This is binding: collect your whole finish and take the discard at most **three times across turns**. You cannot lay partial melds.","spade")
        callout("Konkan layout","Lay **10 cards in valid melds + one separate four-card meld**, then discard the last card. You may use **one card for Ta7shi before opening**; then the separate meld has **three cards** instead. It may be a run or set. Opening still needs 51. All new Konkan finish melds stay face-up, even completed four-card sets. A thirteen-card finish after Ta7shi wins Konkan without the fourteen-card Hand bonus. Arrange adjacent groups until the finish button appears.","meld")
        callout("Final Konkan","Cards are dealt **two at a time**. The lowest-scoring side is guaranteed normal play. Other sides with a gap of **100 or less** may play points or declare Konkan. A gap **above 100** forces Konkan. Final Konkan has **unlimited discard pickups**; collecting them never permits a partial opening.","cards")
        callout("Points example","A=200, B=250, C=320, D=400. A is guaranteed, B can choose points or Konkan, and C/D must Konkan. If B finishes normally, B wins the match when A has **at least 50 actual card points** left. With 49, A wins. A Konkan finish wins outright.","number")
        callout("Opposite partners · 2 vs 2","Four players: **You + Dara** against **Narin + Roj**. Partners share their combined score and final-round role. Either partner finishing wins the round for both. The winning partner’s remaining cards give **zero penalty**. A fully unopened losing team receives **100 total**, or **200 total** for a fourteen-card Hand. A mixed normal loss with one opened hand worth 20 is 20+100=120. Scores are shared; hands stay separate. Points challenges count both opponents’ actual remaining cards.","cards")
        bullet("Tied lowest scores use the first seat as the guaranteed side. A player chooses Konkan before drawing; the choice cannot be reversed.")
        section(13)
        para("Choose how strongly your computer opponents play. Every level follows the same rules: only the skill changes.")
        levelNames.forEachIndexed{i,title->callout(title,levelDetails[i],"spade")}
        para("**Computer speed** (Relaxed, Normal or Fast) sets how long computers pause between moves, so you can follow every step.")
        section(14)
        sub("Touch and mouse")
        listOf("Tap the stock or discard pile" to "Draws its top card to start your turn.","Tap a card" to "Selects it; tap again to deselect. Select several cards to meld them together.","Drag within your hand" to "Moves a card to any place, even between turns. Select several first to move them together.","Drag onto a table meld" to "Adds the card to that meld: Ta7shi.","Drag onto the discard pile" to "Discards it. Double-tap a card to do the same.").forEach{(title,detail)->callout(title,detail,"cards")}
        sub("Buttons")
        listOf("Meld" to "Lays selected cards on the table.","Meld all" to "Lays every green-boxed group at once. Each group’s chip also has its own Meld button.","Discard" to "Throws one selected card and ends your turn.","Group & front" to "Moves selected cards to the front, in the order you picked them.","Switch" to "Swaps the two selected cards, then clears selection. Successful card actions and reordering also clear selection.","Clear" to "Deselects every card.","Put back" to "Returns the discard pickup, then draws from stock. The returned card cannot be taken again.","↩ Undo" to "Takes back cards laid this turn, until you discard.","Tap a table meld" to "Adds your selected cards. A meld that can take them lights up gold. The exact card takes a Joker.","Hand / Konkan" to "A normal Hand needs 14 cards in new boxed melds before any drop. A declared or forced Konkan needs the special 10 + 4 layout, or 10 + 3 after one early Ta7shi. Keep one final discard.").forEach{(title,detail)->callout(title,detail,when(title){"Switch"->"switch";"Group & front"->"group";"Clear"->"close";"↩ Undo","Put back"->"undo";else->"meld"})}
        val closing=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;gravity=Gravity.CENTER;setPadding(dp(16),dp(24),dp(16),dp(24));background=rounded(AndroidTheme.alpha(GOLD,.06f),AndroidTheme.alpha(GOLD,.16f),18f)}
        closing.addView(GuideCardsView(this,painter,"A♠ A♥ A♣ A♦",fan=true).also{guideCardViews.add(it)},LinearLayout.LayoutParams(-1,dp(90)))
        closing.addView(text("That’s the whole game. Good luck at the table!",19f,CREAM,true).apply{gravity=Gravity.CENTER},spaced(-1,-2,14));closing.addView(text("Lowest score wins · open with 51 · watch out for a Hand",13f,DIM).apply{gravity=Gravity.CENTER},spaced(-1,-2,8))
        val end=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER};end.addView(button("Back to top"){sheetScroll?.smoothScrollTo(0,0)},LinearLayout.LayoutParams(0,dp(44),1f));end.addView(button("Close guide",true){closeSheet()},LinearLayout.LayoutParams(0,dp(44),1f).apply{leftMargin=dp(12)});closing.addView(end,spaced(-1,-2,18));body.addView(closing,spaced(-1,-2,44))
        showGuideSurface(body,headings)
    }

    private fun showGuideSurface(body:View,headings:List<View>){
        val overlay=FrameLayout(this).apply{isClickable=true;tag=if(settingsShowing)"konkan.settings.sheet" else "konkan.help.sheet"}
        val surface=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;background=RoomFeltDrawable(resources.displayMetrics.density);clipToOutline=true
            outlineProvider=object:android.view.ViewOutlineProvider(){override fun getOutline(view:View,outline:Outline){val r=dp(30);outline.setRoundRect(0,0,view.width,view.height+r,r.toFloat())}}
        }
        val header=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL;setPadding(dp(16),dp(10),dp(8),dp(10));setBackgroundColor(AndroidTheme.alpha(Color.BLACK,.15f))}
        header.addView(LinearLayout(this).apply{orientation=LinearLayout.VERTICAL;addView(label("How to play Konkan",28f,CREAM,true));addView(label("♣ ♦ ♠ ♥   Iraqi Konkan · your table’s rules",13f,DIM),spaced(-1,-2,5))},LinearLayout.LayoutParams(0,-2,1f))
        header.addView(FrameLayout(this).apply{addView(GlyphView(this@MainActivity,"close",DIM,26f),FrameLayout.LayoutParams(-1,-1));contentDescription="Close guide";setOnClickListener{closeSheet()}},LinearLayout.LayoutParams(dp(44),dp(44)))
        surface.addView(header);surface.addView(divider(.2f),LinearLayout.LayoutParams(-1,dp(1)))
        val chipRow=LinearLayout(this).apply{orientation=LinearLayout.HORIZONTAL;setPadding(dp(16),dp(10),dp(16),dp(10))}
        val chips=GUIDE_SHORT.mapIndexed{i,title->label("${i+1}  $title",12f,CREAM).apply{typeface=AndroidTheme.medium;gravity=Gravity.CENTER;setPadding(dp(12),dp(8),dp(12),dp(8));contentDescription="Section ${i+1}: ${GUIDE_TITLES[i]}";setOnClickListener{sheetScroll?.smoothScrollTo(0,headings[i].top)}}.also{chipRow.addView(it,LinearLayout.LayoutParams(-2,-2).apply{if(i>0)leftMargin=dp(8)})}}
        val chipScroll=HorizontalScrollView(this).apply{isHorizontalScrollBarEnabled=false;setBackgroundColor(AndroidTheme.alpha(Color.BLACK,.1f));addView(chipRow)}
        surface.addView(chipScroll);surface.addView(divider(.12f),LinearLayout.LayoutParams(-1,dp(1)))
        val scroll=ScrollView(this).apply{isVerticalScrollBarEnabled=false;addView(body,FrameLayout.LayoutParams(-1,-2))};surface.addView(scroll,LinearLayout.LayoutParams(-1,0,1f))
        var active=-1
        fun updateIndex(){val index=headings.indexOfLast{it.top<=scroll.scrollY+dp(18)}.coerceAtLeast(0);if(index==active)return;active=index
            chips.forEachIndexed{i,chip->val selected=i==index;chip.isSelected=selected;chip.setTextColor(if(selected)PANEL else CREAM);chip.background=rounded(if(selected)GOLD else AndroidTheme.alpha(Color.WHITE,.07f),if(selected)Color.TRANSPARENT else AndroidTheme.alpha(GOLD,.24f),100f)}
            chipScroll.smoothScrollTo(max(0,chips[index].left-(chipScroll.width-chips[index].width)/2),0)
        }
        scroll.setOnScrollChangeListener{_,_,_,_,_->updateIndex()}
        attachSheet(overlay, surface, scroll, guide = true)
        scroll.post{updateIndex()}
    }

    private fun column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(24), dp(24), dp(24), dp(24)) }
    private fun scroll(content: View) = ScrollView(this).apply { addView(content, FrameLayout.LayoutParams(-1, -2)) }
    private fun label(text: String, size: Float, color: Int, serif: Boolean = false) = TextView(this).apply {
        this.text = text; textSize = size; setTextColor(color); typeface = if (serif) Typeface.create("serif", Typeface.NORMAL) else Typeface.create("sans-serif", Typeface.NORMAL)
        includeFontPadding = false
    }
    private fun button(text: String, prominent: Boolean = false, action: () -> Unit) = label(text, 16f, if (prominent) FELT else CREAM).apply {
        gravity = Gravity.CENTER; isClickable = true; isFocusable = true
        background = rounded(if (prominent) GOLD else Color.argb(14, 255, 255, 255), if (prominent) GOLD else Color.argb(95, 215, 187, 119), 10f)
        setOnClickListener { action() }
    }
    private fun rounded(fill: Int, stroke: Int, radius: Float) = PaletteRoundedDrawable(resources.displayMetrics.density,fill,stroke,radius)
    private fun spaced(width: Int, height: Int, top: Int) = LinearLayout.LayoutParams(width, height).apply { topMargin = dp(top) }
    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
    private fun dp(value: Float): Int = (value * resources.displayMetrics.density).toInt()
    private fun present(dialog: AlertDialog) {
        dialog.setOnShowListener {
            dialog.window?.setBackgroundDrawable(rounded(PANEL, Color.argb(85, 215, 187, 119), 15f))
            dialog.getButton(AlertDialog.BUTTON_POSITIVE)?.setTextColor(GOLD)
            dialog.getButton(AlertDialog.BUTTON_NEGATIVE)?.setTextColor(DIM)
        }
        dialog.show()
    }

    companion object {
        private val GUIDE_TITLES=listOf("The goal","Cards and the deal","Your turn","Runs and sets","Card points","Holding your hand","Opening with 51","Ta7shi: adding to the table","The Joker","Taking the discard","Finishing: Win or Hand","Scoring","Rounds, Konkan and teams","Computer levels","Controls and shortcuts")
        private val GUIDE_SHORT=listOf("Goal","Cards","Your turn","Runs & sets","Points","Your hand","Open with 51","Ta7shi","Joker","Discard pile","Finishing","Scoring","Match rounds","Levels","Controls")
        private val FELT get() = AndroidTheme.palette.feltBase
        private val PANEL get() = AndroidTheme.palette.panel
        private val CREAM get() = AndroidTheme.palette.cream
        private val GOLD get() = AndroidTheme.palette.accent
        private val DIM get() = AndroidTheme.palette.dim
    }
}

/** Retains its color roles so an attached settings sheet can change palette in place. */
private class PaletteRoundedDrawable(density:Float,fill:Int,stroke:Int,radius:Float):GradientDrawable(){
    private var fillInk=fill;private var strokeInk=stroke;private var lineWidth=(density).toInt()
    init{setColor(fill);cornerRadius=radius*density;setStroke(lineWidth,stroke)}
    override fun setColor(color:Int){fillInk=color;super.setColor(color)}
    override fun setStroke(width:Int,color:Int){lineWidth=width;strokeInk=color;super.setStroke(width,color)}
    fun retint(old:AndroidTheme.Palette,new:AndroidTheme.Palette){setColor(AndroidTheme.retint(fillInk,old,new));setStroke(lineWidth,AndroidTheme.retint(strokeInk,old,new))}
}

/** Cached transparent 120-point weave, with the same light and vignette as SwiftUI. */
private class RoomFeltDrawable(private val density:Float,private val vignette:Boolean=false,private val toolbarInset:()->Int={0}):Drawable(){
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    private var width=0;private var height=0;private var key=""
    private var light:Shader?=null;private var rim:Shader?=null
    private val weave:Shader by lazy {
        val side=ceil(120*density).toInt();val bitmap=Bitmap.createBitmap(side,side,Bitmap.Config.ARGB_8888);val c=Canvas(bitmap);val grainPaint=Paint(Paint.ANTI_ALIAS_FLAG)
        c.scale(side/120f,side/120f)
        for(row in 0 until 30)for(col in 0 until 30)if((row*17+col*13)%5==0){
            grainPaint.color=if((row+col)%2==0)Color.argb(9,255,255,255)else Color.argb(19,0,0,0)
            val x=col*4f+(row*7+col)%3;val y=row*4f+(col*3+row)%3;c.drawRect(x,y,x+.65f,y+1.25f,grainPaint)
        }
        BitmapShader(bitmap,Shader.TileMode.REPEAT,Shader.TileMode.REPEAT).apply{setLocalMatrix(Matrix().apply{setScale(120*density/side,120*density/side)})}
    }
    override fun draw(c:Canvas){
        val b=bounds
        if(b.isEmpty)return
        val p=AndroidTheme.palette
        if(b.width()!=width||b.height()!=height||key!=AndroidTheme.tableTheme){
            width=b.width();height=b.height();key=AndroidTheme.tableTheme
            light=RadialGradient(width*.5f,height*.38f,max(width,height)*.72f,intArrayOf(p.feltLight,p.feltDark),null,Shader.TileMode.CLAMP)
            val end=max(width,height)*.8f;val start=min(width,height)*.3f/end
            rim=RadialGradient(width*.5f,height*.5f,end,intArrayOf(Color.TRANSPARENT,Color.TRANSPARENT,Color.argb(82,0,0,0)),floatArrayOf(0f,start,1f),Shader.TileMode.CLAMP)
        }
        c.save();c.translate(b.left.toFloat(),b.top.toFloat());paint.shader=null;paint.color=p.feltBase;c.drawRect(0f,0f,width.toFloat(),height.toFloat(),paint)
        paint.shader=light;c.drawRect(0f,0f,width.toFloat(),height.toFloat(),paint);paint.shader=weave;c.drawRect(0f,0f,width.toFloat(),height.toFloat(),paint)
        if(vignette){paint.shader=rim;c.drawRect(0f,0f,width.toFloat(),height.toFloat(),paint)}
        paint.shader=null
        val statusHeight=toolbarInset();if(statusHeight>0){paint.color=AndroidTheme.toolbarColor;c.drawRect(0f,0f,width.toFloat(),statusHeight.toFloat(),paint)}
        c.restore()
    }
    override fun setAlpha(alpha:Int){};override fun setColorFilter(filter:ColorFilter?){}
    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")override fun getOpacity()=PixelFormat.OPAQUE
}

private class GlyphView(context:Context,private val name:String,ink:Int,private val size:Float):View(context){
    var ink=ink;set(value){if(field!=value){field=value;invalidate()}}
    override fun onDraw(c:Canvas){super.onDraw(c);AndroidTheme.drawIcon(c,name,width*.5f,height*.5f,size*resources.displayMetrics.density,ink)}
}
private class RadioMarkView(context:Context,checked:Boolean):View(context){
    var checked=checked;set(value){if(field!=value){field=value;invalidate()}}
    private val p=Paint(Paint.ANTI_ALIAS_FLAG)
    override fun onDraw(c:Canvas){val d=resources.displayMetrics.density;p.color=if(checked)AndroidTheme.palette.accent else AndroidTheme.alpha(AndroidTheme.palette.dim,.6f);p.style=Paint.Style.STROKE;p.strokeWidth=1.5f*d;c.drawCircle(width*.5f,height*.5f,width*.5f-.75f*d,p)
        if(checked){p.style=Paint.Style.FILL;c.drawCircle(width*.5f,height*.5f,max(0f,width*.5f-4*d),p)}}
}
private class ToggleMarkView(context:Context,checked:Boolean):View(context){
    var checked=checked;set(value){if(field!=value){field=value;invalidate()}}
    private val p=Paint(Paint.ANTI_ALIAS_FLAG)
    override fun onDraw(c:Canvas){val d=resources.displayMetrics.density;val radius=height*.5f;p.color=if(checked)AndroidTheme.palette.accent else Color.argb(70,230,230,230);c.drawRoundRect(0f,0f,width.toFloat(),height.toFloat(),radius,radius,p)
        p.color=Color.WHITE;p.setShadowLayer(2*d,0f,d,Color.argb(50,0,0,0));c.drawCircle(if(checked)width-radius else radius,radius,radius-2*d,p);p.clearShadowLayer()}
}
private class SealView(context:Context):View(context){
    private val p=Paint(Paint.ANTI_ALIAS_FLAG)
    override fun onDraw(c:Canvas){drawSeal(c,width*.5f,height*.5f,min(width,height).toFloat(),p)}
}
private fun drawSeal(c:Canvas,cx:Float,cy:Float,diameter:Float,p:Paint){
    val palette=AndroidTheme.palette;val r=diameter*.5f;p.style=Paint.Style.FILL;p.color=palette.panel;c.drawCircle(cx,cy,r,p)
    p.shader=RadialGradient(cx,cy,r,intArrayOf(AndroidTheme.alpha(palette.accent,.22f),Color.TRANSPARENT),null,Shader.TileMode.CLAMP);c.drawCircle(cx,cy,r,p);p.shader=null
    p.style=Paint.Style.STROKE;p.color=palette.accent;p.strokeWidth=max(1f,diameter*.03f);c.drawCircle(cx,cy,r-p.strokeWidth*.5f,p)
    p.color=AndroidTheme.alpha(palette.accent,.4f);p.strokeWidth=.75f;c.drawCircle(cx,cy,r-diameter*.085f,p);p.style=Paint.Style.FILL
    AndroidTheme.drawIcon(c,"spade",cx,cy,diameter*.44f,palette.accent)
}

private class SeatDiagramView(context:Context,private val seats:Int,private val selected:Boolean):View(context){
    private val p=Paint(Paint.ANTI_ALIAS_FLAG)
    override fun onDraw(c:Canvas){val d=resources.displayMetrics.density;c.save();c.scale(d,d);val side=min(width,height)/d;val seat=side*.27f;val orbit=(side-seat)/2;val palette=AndroidTheme.palette
        p.style=Paint.Style.FILL;p.color=palette.feltLight;c.drawCircle(side/2,side/2,side*.26f,p);p.style=Paint.Style.STROKE;p.color=AndroidTheme.alpha(palette.accent,if(selected).95f else .5f);p.strokeWidth=if(selected)1.6f else 1.1f;c.drawCircle(side/2,side/2,side*.26f,p)
        p.style=Paint.Style.FILL;p.color=Color.WHITE;c.drawRoundRect(side*.49f,side*.42f,side*.6f,side*.58f,1f,1f,p);p.color=Color.rgb(160,35,44);c.drawRoundRect(side*.39f,side*.42f,side*.49f,side*.58f,1f,1f,p)
        for(i in 0 until seats){val a=i.toDouble()/seats*PI*2;val x=side/2+sin(a).toFloat()*orbit;val y=side/2+cos(a).toFloat()*orbit
            p.style=Paint.Style.FILL;p.color=if(i==0)palette.accent else palette.panel;c.drawCircle(x,y,seat/2,p)
            if(i==0)AndroidTheme.drawIcon(c,"person",x,y,seat*.5f,palette.panel)
            else{p.style=Paint.Style.STROKE;p.strokeWidth=1f;p.color=AndroidTheme.alpha(palette.cream,if(selected).85f else .45f);c.drawCircle(x,y,seat/2,p);p.style=Paint.Style.FILL;p.textSize=seat*.52f;p.typeface=Typeface.create("serif",Typeface.BOLD);p.textAlign=Paint.Align.CENTER;c.drawText(listOf("","N","D","R")[i],x,y-(p.ascent()+p.descent())/2,p);p.textAlign=Paint.Align.LEFT}
        };c.restore()
    }
}

private class ThemeSwatchView(context:Context,private val key:String,checked:Boolean):View(context){
    var checked=checked;set(value){if(field!=value){field=value;invalidate()}}
    private val p=Paint(Paint.ANTI_ALIAS_FLAG);private val box=RectF()
    init{minimumHeight=(78*resources.displayMetrics.density).roundToInt();contentDescription=AndroidTheme.tableNames[AndroidTheme.tableKeys.indexOf(key)];isClickable=true;isFocusable=true}
    override fun onMeasure(w:Int,h:Int){super.onMeasure(w,h);setMeasuredDimension(measuredWidth,minimumHeight)}
    override fun onDraw(c:Canvas){val d=resources.displayMetrics.density;c.save();c.scale(d,d);val w=width/d;val h=height/d;val theme=AndroidTheme.paletteFor(key);box.set(0f,0f,w,h);p.style=Paint.Style.FILL;p.shader=RadialGradient(w*.5f,h*.36f,70f,intArrayOf(theme.feltLight,theme.feltDark),null,Shader.TileMode.CLAMP);c.drawRoundRect(box,12f,12f,p);p.shader=null
        p.style=Paint.Style.STROKE;p.strokeWidth=1f;p.color=AndroidTheme.alpha(theme.accent,.65f);box.inset(5f,5f);c.drawRoundRect(box,8f,8f,p)
        box.set(if(checked)1.25f else .5f,if(checked)1.25f else .5f,w-if(checked)1.25f else .5f,h-if(checked)1.25f else .5f);p.color=if(checked)AndroidTheme.palette.accent else AndroidTheme.alpha(Color.WHITE,.1f);p.strokeWidth=if(checked)2.5f else 1f;c.drawRoundRect(box,12f,12f,p)
        AndroidTheme.drawIcon(c,"spade",w/2,27f,14f,theme.accent);p.style=Paint.Style.FILL;p.color=theme.cream;p.typeface=if(checked)AndroidTheme.medium else AndroidTheme.sans;p.textSize=11f;p.textAlign=Paint.Align.CENTER;c.drawText(AndroidTheme.tableNames[AndroidTheme.tableKeys.indexOf(key)],w/2,53f,p);p.textAlign=Paint.Align.LEFT
        if(checked){p.color=AndroidTheme.palette.accent;c.drawCircle(w-13f,13f,8.5f,p);AndroidTheme.drawIcon(c,"check",w-13f,13f,11f,AndroidTheme.palette.panel)};c.restore()
    }
}

/** Each preview asks the asynchronous painter only for the one or two textures it displays. */
private class CardPreviewView(context:Context,face:String?=null,private val back:String?=null):View(context){
    init{tag="konkan.settings.preview.${if(back!=null)"back.$back" else "face.${face?:"classic"}"}"}
    private val painter=CardPainter(context).apply{if(face!=null)faceStyle=face;if(back!=null)backStyle=back;onReady={postInvalidateOnAnimation()}}
    private val box=RectF()
    override fun onDraw(c:Canvas){val d=resources.displayMetrics.density;c.save();c.scale(d,d);val w=width/d;val h=height/d
        if(back!=null){box.set((w-82)/2,0f,(w-82)/2+38,min(h,54f));painter.draw(c,Card.joker(104),box,true);box.offset(44f,0f);painter.draw(c,Card.joker(105),box,true)}
        else{box.set(0f,0f,w,h);painter.draw(c,Card(0,Rank.KING,Suit.HEARTS),box)};c.restore()
    }
    override fun onDetachedFromWindow(){painter.dispose();super.onDetachedFromWindow()}
}

/** Small real-card examples share one asynchronous texture worker for the entire guide. */
private class GuideCardsView(context:Context,private val painter:CardPainter,specs:String,private val fan:Boolean=false):View(context){
    private data class Piece(val card:Card?,val back:Boolean=false,val tag:String="",val symbol:String="",var x:Float=0f,var y:Float=0f)
    private val pieces=specs.split(Regex("\\s+")).filter{it.isNotBlank()}.mapIndexed{i,raw->
        val token=raw.removeSuffix("*")
        when(token){
            "+","→"->Piece(null,symbol=token)
            "BK"->Piece(Card.joker(104+i%2),back=true)
            else->if(token.startsWith("JK"))Piece(Card.joker(104+i%2),tag=token.substringAfter("=","")) else {
                val suit=Suit.entries.firstOrNull{token.endsWith(it.symbol)}?:Suit.SPADES
                val rank=Rank.entries.firstOrNull{it.label==token.dropLast(1)}?:Rank.ACE
                Piece(Card((i%2)*52+suit.ordinal*13+rank.rawValue-1,rank,suit))
            }
        }
    }
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    private val box=RectF()
    private var lineWidth=-1
    private var layoutHeight=70f
    init{importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_NO}
    private fun layoutCards(available:Float){
        val key=available.roundToInt();if(key==lineWidth)return;lineWidth=key
        var x=0f;var y=0f
        val tagged=pieces.any{it.tag.isNotEmpty()};val lineHeight=if(tagged)73f else 61f
        pieces.forEach{piece->val width=if(piece.card==null)22f else 36f
            if(x>0&&x+width>available){x=0f;y+=lineHeight+12f}
            piece.x=x;piece.y=y;x+=width+4f
        };layoutHeight=y+lineHeight
    }
    override fun onMeasure(w:Int,h:Int){val d=resources.displayMetrics.density;val available=MeasureSpec.getSize(w);layoutCards(max(36f,available/d));setMeasuredDimension(available,resolveSize(((if(fan)100f else layoutHeight)*d).roundToInt(),h))}
    override fun onDraw(c:Canvas){
        val d=resources.displayMetrics.density;c.save();c.scale(d,d)
        if(fan){val cards=pieces.filter{it.card!=null};val cw=44f;val ch=cw*1.42f;val cx=width/d/2;val base=height/d-8
            cards.forEachIndexed{i,piece->val angle=(i-(cards.size-1)/2f)*8f;c.save();c.rotate(angle,cx,base+ch*.35f);val shift=(i-(cards.size-1)/2f)*8f;box.set(cx-cw/2+shift,base-ch,cx+cw/2+shift,base);painter.draw(c,piece.card!!,box,piece.back);c.restore()}
        }else{
            layoutCards(width/d);pieces.forEach{piece->if(piece.card!=null){box.set(piece.x,piece.y,piece.x+36f,piece.y+51.12f);painter.draw(c,piece.card,box,piece.back)
                if(piece.tag.isNotEmpty()){paint.color=AndroidTheme.palette.accent;paint.typeface=AndroidTheme.medium;paint.textSize=10f;paint.textAlign=Paint.Align.CENTER;c.drawText(piece.tag,piece.x+18f,piece.y+65f,paint);paint.textAlign=Paint.Align.LEFT}
            }else{paint.color=AndroidTheme.palette.accent;paint.typeface=AndroidTheme.sans;paint.textSize=18f;c.drawText(piece.symbol,piece.x+2f,piece.y+31f,paint)}}
        };c.restore()
    }
}

private class MenuHeroView(context:Context,private val preferences:SharedPreferences,private val cardWidth:Float,private val titleSize:Float,private val splash:Boolean=false):View(context){
    private val painter=CardPainter(context).apply{faceStyle=preferences.getString("faces","classic")?:"classic";backStyle=preferences.getString("backs","classic")?:"classic";onReady={postInvalidateOnAnimation()}}
    private val p=Paint(Paint.ANTI_ALIAS_FLAG);private val box=RectF();private val started=System.nanoTime()
    private val menuCards=listOf(Card(60,Rank.NINE,Suit.DIAMONDS),Card(8,Rank.TEN,Suit.DIAMONDS),Card(61,Rank.JACK,Suit.DIAMONDS),Card.joker(104),Card(62,Rank.QUEEN,Suit.SPADES),Card(9,Rank.QUEEN,Suit.HEARTS),Card(63,Rank.QUEEN,Suit.CLUBS))
    private val introCards=listOf(Card(64,Rank.ACE,Suit.SPADES),Card(10,Rank.KING,Suit.HEARTS),Card(65,Rank.QUEEN,Suit.DIAMONDS),Card(11,Rank.JACK,Suit.CLUBS),Card.joker(104))
    private fun ease(t:Float):Float {val x=t.coerceIn(0f,1f);return 1-(1-x).pow(3)}
    override fun onDraw(c:Canvas){val d=resources.displayMetrics.density;val w=width/d;val h=height/d;val t=(System.nanoTime()-started)/1e9f;c.save();c.scale(d,d)
        val cw=if(splash)min(108f,max(50f,min(w*.22f,h*.15f)))else cardWidth
        val title=if(splash)min(72f,max(34f,min(w*.12f,h*.085f)))else titleSize
        val total=cw*2.08f+title*1.36f+max(9.5f,title*.19f)*1.2f
        val top=if(splash)(h-total)/2-h*.025f else 0f
        val leaving=if(splash)(1-((t-1.98f)/.4f).coerceIn(0f,1f))else 1f
        val cards=if(splash)introCards else menuCards;val pivot=if(splash)1.35f else 1.55f;val cardH=cw*1.42f
        cards.forEachIndexed{i,card->
            val landed=if(splash)ease((t-.06f-i*.075f)/.56f)else ease((t-.03f-i*.02f)/.6f)
            val spread=if(splash)ease((t-.68f-i*.03f)/.6f)else landed
            val angle=if(splash)-28f+i*14f else -30f+i*10f
            val launchX=if(splash)listOf(-3.1f,-1.5f,.3f,1.8f,3.3f)[i]*cw*(1-landed)else 0f
            val launchY=if(splash)listOf(4.4f,5f,5.4f,5f,4.4f)[i]*cw*(1-landed)else cw*.18f*(1-landed)
            c.save();c.translate(launchX,launchY);c.rotate(angle*spread,w/2,top+cardH*pivot);box.set(w/2-cw/2,top,w/2+cw/2,top+cardH);painter.draw(c,card,box,false,(255*landed*leaving).roundToInt());c.restore()
        }
        val sealD=cw*if(splash).74f else .64f;val sealY=top+cardH-cw*.14f+sealD/2
        val sealAlpha=if(splash)ease((t-.8f)/.5f)else ease(t/.5f)
        if(sealAlpha>0){c.save();c.scale(sealAlpha,sealAlpha,w/2,sealY);drawSeal(c,w/2,sealY,sealD,p);c.restore()}
        val textY=top+cw*1.92f+cw*.16f;val titleAlpha=if(splash)ease((t-.94f)/1f)else ease(t/.5f)
        drawTracked(c,"KONKAN",w/2,textY,title,AndroidTheme.alpha(AndroidTheme.palette.cream,titleAlpha*leaving),title*.2f,AndroidTheme.serif)
        val subSize=max(9.5f,title*.19f);val subtitleY=textY+title*1.18f+title*.16f
        val subAlpha=if(splash)ease((t-1.14f)/.55f)else ease(t/.5f)
        val textWidth=drawTracked(c,"THE IRAQI CARD ROOM",w/2,subtitleY,subSize,AndroidTheme.alpha(AndroidTheme.palette.accent,subAlpha*leaving),subSize*.32f,AndroidTheme.medium)
        p.color=AndroidTheme.alpha(AndroidTheme.palette.accent,.5f*subAlpha*leaving);p.strokeWidth=1f;c.drawLine(w/2-textWidth/2-10-title*.6f,subtitleY+subSize*.5f,w/2-textWidth/2-10,subtitleY+subSize*.5f,p);c.drawLine(w/2+textWidth/2+10,subtitleY+subSize*.5f,w/2+textWidth/2+10+title*.6f,subtitleY+subSize*.5f,p)
        c.restore();if(t<if(splash)2.4f else .9f)postInvalidateOnAnimation()
    }
    private fun drawTracked(c:Canvas,value:String,cx:Float,top:Float,size:Float,ink:Int,tracking:Float,font:Typeface):Float {
        p.style=Paint.Style.FILL;p.color=ink;p.textSize=size;p.typeface=font
        val widths=value.map{p.measureText(it.toString())};val total=widths.sum()+tracking*(value.length-1);var x=cx-total/2
        value.forEachIndexed{i,ch->c.drawText(ch.toString(),x,top-p.ascent(),p);x+=widths[i]+tracking};return total
    }
    override fun onDetachedFromWindow(){painter.dispose();super.onDetachedFromWindow()}
}

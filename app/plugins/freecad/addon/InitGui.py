import FreeCADGui


class EecasWorkbench(FreeCADGui.Workbench):
    MenuText = "EECaS"
    ToolTip = "Boards from EECaS, and outlines for them"

    def Initialize(self):
        import eecas_link

        names = eecas_link.add_commands()
        self.appendToolbar("EECaS", names)
        self.appendMenu("EECaS", names)

    def GetClassName(self):
        return "Gui::PythonWorkbench"


FreeCADGui.addWorkbench(EecasWorkbench())
